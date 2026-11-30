import type { RequestEvent } from "@sveltejs/kit";
import PocketBase from "pocketbase";
import { describe, expect, it, vi } from "vitest";
import { GET } from "./trail/[id]/+server";

const trailId = "trail0000000001";
const share = "a".repeat(32);
const shareQuery = `share=${share}`;
const strictQuery = "photoInventory=required";
const exportQuery = "photoInventory=export";
const header = "X-Wanderer-Photo-Inventory";

function requestUrl(input: RequestInfo | URL): URL {
    return new URL(input instanceof Request ? input.url : String(input));
}

function photo(index: number, association: { trail: string } | { waypoint: string }) {
    const asset = `asset${String(index).padStart(10, "0")}`;
    return {
        id: `links${String(index).padStart(10, "0")}`, ...association, asset,
        expand: { asset: { id: asset, type: "photo", storage_mode: "link_private", file: "" } },
    };
}

function waypoint(index: number) {
    return { id: `point${String(index).padStart(10, "0")}`, trail: trailId, lat: 47, lon: 8, distance_from_start: index };
}

function page(url: URL, items: { id: string; [key: string]: unknown }[]) {
    const current = Number(url.searchParams.get("page"));
    const perPage = Number(url.searchParams.get("perPage"));
    const cursor = url.searchParams.get("filter")?.match(/ && id > "([a-z0-9]{15})"$/)?.[1];
    const tail = cursor ? items.filter((item) => item.id > cursor) : items;
    return Response.json({
        page: current, perPage, totalItems: tail.length, totalPages: Math.ceil(tail.length / perPage),
        items: tail.slice((current - 1) * perPage, current * perPage),
    });
}

function fixture(
    expand: unknown,
    proof: (url: URL, collection: string, init?: RequestInit) => Response | Promise<Response> = (url) => page(url, []),
    parent: { storedId?: string; handle?: string; public?: boolean } = {},
) {
    const transport = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
        const url = requestUrl(input);
        const options = input instanceof Request ? { headers: input.headers, signal: input.signal } : init;
        if (url.pathname === `/remote/trail/${trailId}`) {
            if (!parent.public && new Headers(options?.headers).get("Authorization") !== "owner-token" && url.searchParams.get("share") !== share) {
                return Response.json({ message: "forbidden" }, { status: 403 });
            }
            if (parent.handle && url.searchParams.get("handle") !== parent.handle) {
                return Response.json({ message: "Trail not found" }, { status: 404 });
            }
            return Response.json({ id: parent.storedId ?? trailId, name: "Summit", public: parent.public ?? false, expand });
        }
        const collection = url.pathname.match(/^\/api\/collections\/([^/]+)\/records$/)?.[1];
        if (!collection) throw new Error(`Unexpected read ${url.pathname}`);
        return proof(url, collection, options);
    });
    function request(query = strictQuery, token = "owner-token", signal?: AbortSignal) {
        const pb = new PocketBase("https://pb.example");
        pb.authStore.save(token);
        const url = new URL(`https://app.example/api/v1/trail/${trailId}?${query}`);
        return GET({ url, params: { id: trailId }, request: new Request(url, { signal }), locals: { pb }, fetch: transport } as unknown as RequestEvent);
    }
    return { request, transport };
}

async function expectUnavailable(response: Response) {
    expect(response.status).toBe(503);
    expect(response.headers.has(header)).toBe(false);
    expect(await response.json()).toEqual({ message: "asset_inventory_unavailable" });
}

describe("strict trail photo inventory", () => {
    it("confirms omitted empty inventories explicitly without changing the Trail shape", async () => {
        const f = fixture({ category: { id: "hiking" } });
        const response = await f.request(`${strictQuery}&expand=category`);
        expect(response.status).toBe(200);
        expect(response.headers.get(header)).toBe("complete");
        expect(response.headers.get("Vary")).toBe("Accept");
        expect(response.headers.get("Cache-Control")).toBe("no-store");
        expect(requestUrl(f.transport.mock.calls[0][0]).searchParams.get("expand")?.split(","))
            .toContain("waypoints_via_trail.waypoint_assets_via_waypoint.asset");
        expect(await response.json()).toMatchObject({
            id: trailId, name: "Summit", photos: [],
            expand: { category: { id: "hiking" }, trail_assets_via_trail: [], waypoints_via_trail: [] },
        });
    });

    it.each(["fields=id,photos", "fields="])("rejects projection (%s) before reading the backend", async (fields) => {
        const f = fixture({});
        const response = await f.request(`${strictQuery}&${fields}`);
        expect(response.status).toBe(400);
        expect(response.headers.has(header)).toBe(false);
        expect(await response.json()).toEqual({ message: "photo_inventory_incompatible_fields" });
        expect(f.transport).not.toHaveBeenCalled();
    });

    it("uses only the caller's share for all pages, completing short/truncated children and both photo relations", async () => {
        const waypoints = Array.from({ length: 1001 }, (_, index) => waypoint(index));
        const routePhotos = Array.from({ length: 1101 }, (_, index) => photo(index, { trail: trailId }));
        const waypointPhotos = Array.from({ length: 1001 }, (_, index) => photo(index + 2000, { waypoint: waypoints[0].id }));
        const f = fixture({
            trail_assets_via_trail: routePhotos.slice(0, 1000),
            // The upstream backrelation cap applies before view rules, so
            // even an expansion with fewer than 1000 rows is not proof.
            waypoints_via_trail: [waypoints[0]],
            summit_logs_via_trail: [{ id: "log000000000001", date: "2026-01-01" }],
        }, (url, collection, init) => {
            expect(new Headers(init?.headers).has("Authorization")).toBe(false);
            expect(url.searchParams.get("share")).toBe(share);
            expect(url.searchParams.get("perPage")).toBe("500");
            expect(url.searchParams.get("sort")).toBe("id");
            const filter = url.searchParams.get("filter")!;
            const scope = filter.replace(/^\((.*)\) && id > "[a-z0-9]{15}"$/, "$1");
            if (collection === "trail_assets") {
                expect(url.searchParams.get("expand")).toBe("asset");
                expect(scope).toBe(`trail = "${trailId}"`);
                return page(url, routePhotos);
            }
            if (collection === "waypoints") {
                expect(scope).toBe(`trail = "${trailId}"`);
                expect(url.searchParams.get("expand")).toContain("author");
                return page(url, waypoints);
            }
            if (collection === "waypoint_assets") {
                expect(scope.length).toBeLessThanOrEqual(3000);
                expect(url.searchParams.get("expand")).toBe("asset");
                return page(url, filter.includes(waypoints[0].id) ? waypointPhotos : []);
            }
            throw new Error(`Strict detail should not need ${collection}`);
        });
        const response = await f.request(`${strictQuery}&${shareQuery}&handle=remote&expand=waypoints_via_trail.author,summit_logs_via_trail`, "");
        expect(response.status, await response.clone().text()).toBe(200);
        expect(response.headers.get(header)).toBe("complete");
        const trail = await response.json();
        expect(trail.photos).toHaveLength(1101);
        expect(trail.photos[1100]).toBe(`/api/v1/assets/${routePhotos[1100].asset}/file?${shareQuery}`);
        expect(trail.expand.waypoints_via_trail).toHaveLength(1001);
        expect(trail.expand.waypoints_via_trail[0].photos).toHaveLength(1001);
        expect(trail.expand.waypoints_via_trail[0].photos[1000]).toBe(`/api/v1/assets/${waypointPhotos[1000].asset}/file?${shareQuery}`);
        expect(trail.expand.waypoints_via_trail[1000].photos).toEqual([]);
        expect(trail.expand.summit_logs_via_trail).toHaveLength(1);
        const urls = f.transport.mock.calls.map(([url]) => requestUrl(url));
        expect(urls[0].searchParams.has("handle")).toBe(false);
        expect(urls[0].searchParams.has("photoInventory")).toBe(false);
        const waypointQueries = urls.filter((url) => url.pathname.includes("/waypoints/records"));
        expect(waypointQueries.map((url) => url.searchParams.get("page"))).toEqual(["1", "1", "1"]);
        expect(waypointQueries.map((url) => url.searchParams.get("filter"))).toEqual([
            `trail = "${trailId}"`, `(trail = "${trailId}") && id > "${waypoints[499].id}"`, `(trail = "${trailId}") && id > "${waypoints[999].id}"`,
        ]);
        expect(urls.filter((url) => url.pathname.includes("/waypoint_assets/records") && url.searchParams.get("filter")?.includes(waypoints[0].id)).map((url) => url.searchParams.get("page"))).toEqual(["1", "1", "1"]);
        expect(urls.some((url) => /summit_logs?(_assets)?\/records/.test(url.pathname))).toBe(false);
    });

    it("does not consult child/photo collections if the caller cannot view the trail", async () => {
        const f = fixture({});
        const response = await f.request(`${strictQuery}&share=wrong`, "");
        expect(response.status).toBe(403);
        expect(response.headers.has(header)).toBe(false);
        expect(f.transport).toHaveBeenCalledOnce();
    });

    it("recovers a missing asset expansion from an authorized proof", async () => {
        const link = photo(0, { trail: trailId });
        const f = fixture({ trail_assets_via_trail: [{ ...link, expand: {} }] }, (url, collection, init) => {
            expect(new Headers(init?.headers).get("Authorization")).toBe("owner-token");
            return page(url, collection === "trail_assets" ? [link] : []);
        });
        const response = await f.request();
        expect(response.status).toBe(200);
        expect(response.headers.get(header)).toBe("complete");
        expect((await response.json()).photos).toEqual([`/api/v1/assets/${link.asset}/file`]);
    });

    it("retains known unavailable copies and shifts the cover to the corresponding full photo index", async () => {
        const point = waypoint(0);
        const unavailable = (index: number, target: { trail: string } | { waypoint: string }) => {
            const link = photo(index, target);
            return { ...link, expand: { asset: { ...link.expand.asset, storage_mode: "copy" } } };
        };
        const routeCopy = unavailable(0, { trail: trailId });
        const waypointCopy = unavailable(2, { waypoint: point.id });
        const coverLink = photo(1, { trail: trailId });
        const cover = { ...coverLink, is_thumbnail: true,
            expand: { asset: { ...coverLink.expand.asset, storage_mode: "copy", collectionId: "assets", file: "cover.jpg" } },
        };
        const coverURL = `/api/v1/files/assets/${cover.asset}/cover.jpg?${shareQuery}`;
        const nativePoint = { ...point, expand: { waypoint_assets_via_waypoint: [waypointCopy] } };
        const f = fixture({ trail_assets_via_trail: [routeCopy, cover], waypoints_via_trail: [nativePoint] }, (url, collection) =>
            page(url, collection === "trail_assets" ? [routeCopy, cover] : collection === "waypoints" ? [point] : [waypointCopy]));
        const response = await f.request(`${strictQuery}&${shareQuery}`, "");
        expect(response.headers.get(header)).toBe("complete");
        expect(await response.json()).toMatchObject({
            photos: [`/api/v1/assets/${routeCopy.asset}/file?${shareQuery}`, coverURL],
            thumbnail: 1,
            expand: {
                trail_assets_via_trail: [routeCopy, cover],
                waypoints_via_trail: [{ id: point.id, photos: [`/api/v1/assets/${waypointCopy.asset}/file?${shareQuery}`] }],
            },
        });
        const ordinary = await f.request(shareQuery, "");
        expect(ordinary.headers.has(header)).toBe(false);
        expect(await ordinary.json()).toMatchObject({
            photos: [coverURL],
            thumbnail: 0,
            expand: { waypoints_via_trail: [{ photos: [] }] },
        });
    });

    it.each([
        { type: "photo", storage_mode: "copy" }, // An absent file isn't explicitly empty.
        { type: "photo", storage_mode: "link_private" },
        { type: "photo", storage_mode: "copy", file: null },
        { type: "photo", storage_mode: "unknown", file: "name.jpg", collectionId: "assets" },
        { type: "other", storage_mode: "copy", file: "" },
        { id: "wrong0000000001", type: "photo", storage_mode: "copy", file: "" },
    ])("rejects unresolved or malformed expanded asset metadata %o", async (metadata) => {
        const link = photo(0, { trail: trailId });
        const f = fixture({}, (url, collection) => page(url, collection === "trail_assets" ?
            [{ ...link, expand: { asset: { id: link.asset, ...metadata } } }] : []));
        await expectUnavailable(await f.request());
    });

    it("fills omitted waypoints with both nonempty and confirmed empty photo lists", async () => {
        const point = waypoint(0);
        const link = photo(0, { waypoint: point.id });
        const f = fixture({}, (url, collection) => page(url, collection === "waypoints"
            ? [point, waypoint(1)] : collection === "waypoint_assets" ? [link] : []));
        const response = await f.request();
        expect(response.headers.get(header)).toBe("complete");
        expect(await response.json()).toMatchObject({
            photos: [],
            expand: { waypoints_via_trail: [
                { id: point.id, photos: [`/api/v1/assets/${link.asset}/file`] },
                { id: waypoint(1).id, photos: [] },
            ] },
        });
    });

    it.each(["still absent", "omitted", "unrelated", "invalid metadata"])("cannot silently drop an advertised asset (%s)", async (result) => {
        const link = photo(0, { trail: trailId });
        const f = fixture({ trail_assets_via_trail: [{ ...link, expand: {} }] }, (url, collection) => {
            if (collection !== "trail_assets" || result === "omitted") return page(url, []);
            if (result === "unrelated") return page(url, [{ ...link, trail: "private00000001" }]);
            if (result === "invalid metadata") return page(url, [{ ...link, expand: { asset: { id: link.asset, type: "photo" } } }]);
            return page(url, [{ ...link, expand: {} }]);
        });
        await expectUnavailable(await f.request());
    });

    it("does not lose a previously advertised waypoint or its advertised photo", async () => {
        const point = waypoint(0);
        const link = photo(0, { waypoint: point.id });
        const expandedPoint = { ...point, expand: { waypoint_assets_via_waypoint: [{ ...link, expand: {} }] } };
        for (const dropWaypoint of [true, false]) {
            const f = fixture({ waypoints_via_trail: [expandedPoint] }, (url, collection) => page(url, collection === "waypoints" && !dropWaypoint ? [point] : []));
            await expectUnavailable(await f.request());
        }
    });

    it.each(["waypoints", "trail_assets", "waypoint_assets"])("returns unavailable when an authorized %s proof is denied", async (denied) => {
        const f = fixture({}, (url, collection) => collection === denied
            ? Response.json({ message: "internal denied response; do not expose it" }, { status: 403 })
            : page(url, collection === "waypoints" ? [waypoint(0)] : []));
        await expectUnavailable(await f.request());
    });

    it("does not certify malformed expansions or an inconsistent waypoint proof", async () => {
        await expectUnavailable(await fixture([]).request());
        await expectUnavailable(await fixture({}, (url, collection) => page(url, collection === "waypoints"
            ? [{ ...waypoint(0), trail: "private00000001" }] : [])).request());
        await expectUnavailable(await fixture({}, (url, collection) => page(url, collection === "waypoints"
            ? [{ ...waypoint(0), expand: [] }] : [])).request());
    });

    it("keeps a continuously visible waypoint when a delete and insert move the offset boundary", async () => {
        const start = Array.from({ length: 501 }, (_, i) => waypoint(i));
        const changed = [...start.slice(1), waypoint(501)];
        let waypointReads = 0;
        const f = fixture({}, (url, collection) => {
            if (collection !== "waypoints") return page(url, []);
            return page(url, waypointReads++ === 0 ? start : changed);
        });
        const response = await f.request();
        expect(response.headers.get(header)).toBe("complete");
        const body = await response.json();
        expect(body.expand.waypoints_via_trail.map((p: { id: string }) => p.id))
            .toEqual([...start, waypoint(501)].map((p) => p.id));
        expect(waypointReads).toBe(2);
    });

    it.each([0, 1])("proves the next ID tail after a full page whose COUNT is 500 (%i rows in tail)", async (tailSize) => {
        const links = Array.from({ length: 500 + tailSize }, (_, index) => photo(index, { trail: trailId }));
        const scope = `trail = "${trailId}"`;
        const tailFilter = `(${scope}) && id > "${links[499].id}"`;
        const filters: string[] = [];
        const f = fixture({}, (url, collection) => {
            if (collection !== "trail_assets") return page(url, []);
            const filter = url.searchParams.get("filter")!;
            filters.push(filter);
            expect(url.searchParams.get("page")).toBe("1");
            // PocketBase runs COUNT and items concurrently. COUNT may see
            // 500 even with a continuously visible row beyond the full page.
            return page(url, filter === scope ? links.slice(0, 500) : links);
        });
        const response = await f.request();
        expect(response.headers.get(header)).toBe("complete");
        expect((await response.json()).photos).toEqual(links.map((link) => `/api/v1/assets/${link.asset}/file`));
        expect(filters).toEqual([scope, tailFilter]);
    });

    it.each(["malformed", "truncated", "later failure", "lower id", "repeated id", "malformed id"])("rejects %s pagination instead of returning a complete header", async (failure) => {
        const links = Array.from({ length: 501 }, (_, index) => photo(index, { trail: trailId }));
        let pages = 0;
        const f = fixture({}, (url, collection) => {
            if (collection !== "trail_assets") return page(url, []);
            if (failure === "malformed") return Response.json({ items: null });
            if (pages++ === 0) return page(url, links);
            if (failure === "later failure") return Response.json({ message: "busy" }, { status: 503 });
            const end = links[500];
            const items = failure === "truncated" ? [] : [{
                ...end, id: failure === "lower id" ? links[12].id : failure === "repeated id" ? links[499].id : "not a record id",
            }];
            return Response.json({ page: 1, perPage: 500, totalPages: 1, totalItems: 1, items });
        });
        await expectUnavailable(await f.request());
    });

    it("returns unavailable if a proof times out even when the transport does not settle", async () => {
        const timeout = new AbortController();
        const spy = vi.spyOn(AbortSignal, "timeout").mockReturnValue(timeout.signal);
        try {
            let downstream: AbortSignal | null | undefined;
            const f = fixture({}, (url, collection, init) => {
                if (collection !== "waypoints") return page(url, []);
                downstream = init?.signal;
                timeout.abort(new DOMException("Timed out", "TimeoutError"));
                return new Promise<Response>(() => {});
            });
            await expectUnavailable(await f.request());
            expect(spy).toHaveBeenCalled();
            expect(downstream?.aborted).toBe(true);
        } finally {
            spy.mockRestore();
        }
    });

    it("does not tighten an ordinary view when photo proof fails", async () => {
        const f = fixture({}, () => Response.json({ message: "busy" }, { status: 503 }));
        const response = await f.request("");
        expect(response.status).toBe(200);
        expect(response.headers.has(header)).toBe(false);
        expect(await response.json()).toMatchObject({ id: trailId, name: "Summit" });
        expect(f.transport.mock.calls.every(([url]) => requestUrl(url).pathname !== "/api/collections/waypoints/records")).toBe(true);
    });
});

describe("single-trail ZIP photo inventory", () => {
    it("proves the resolved trail's direct photo links using the same private share and remote handle", async () => {
        const storedId = "cache0000000001";
        const handle = "@walker@remote.example";
        const point = { ...waypoint(0), trail: storedId };
        const log = { id: "log000000000001", date: "2026-11-01", text: "At the top" };
        const linked = photo(0, { trail: storedId });
        const copy = photo(1, { trail: storedId });
        copy.expand.asset = { ...copy.expand.asset, storage_mode: "copy" };
        const f = fixture({
            trail_assets_via_trail: [{ ...linked, expand: {} }],
            waypoints_via_trail: [point],
            summit_logs_via_trail: [log],
        }, (url, collection, init) => {
            expect(new Headers(init?.headers).has("Authorization")).toBe(false);
            expect(url.searchParams.get("share")).toBe(share);
            expect(url.searchParams.get("filter")).toBe(`trail = "${storedId}"`);
            expect(url.searchParams.get("expand")).toBe("asset");
            expect(collection).toBe("trail_assets");
            return page(url, [linked, copy]);
        }, { storedId, handle });
        const response = await f.request(`${exportQuery}&${shareQuery}&handle=${encodeURIComponent(handle)}&expand=waypoints_via_trail.waypoint_assets_via_waypoint.asset`, "");
        expect(response.status, await response.clone().text()).toBe(200);
        expect(response.headers.get(header)).toBe("complete");
        expect(response.headers.get("Vary")).toBe("Accept");
        expect(response.headers.get("Cache-Control")).toBe("no-store");
        expect(await response.json()).toMatchObject({
            id: storedId,
            photos: [linked, copy].map(({ asset }) => `/api/v1/assets/${asset}/file?${shareQuery}`),
            expand: { trail_assets_via_trail: [linked, copy], waypoints_via_trail: [point], summit_logs_via_trail: [log] },
        });
        const urls = f.transport.mock.calls.map(([input]) => requestUrl(input));
        expect(urls).toHaveLength(2);
        expect(urls[0].searchParams.get("handle")).toBe(handle);
        expect(urls[0].searchParams.get("share")).toBe(share);
        expect(urls[0].searchParams.has("photoInventory")).toBe(false);
        expect(urls[0].searchParams.get("expand")?.split(",")).toEqual(expect.arrayContaining([
            "waypoints_via_trail", "summit_logs_via_trail", "trail_assets_via_trail.asset",
        ]));
        expect(urls[0].searchParams.get("expand")).not.toMatch(/waypoint_assets|summit_log_assets/);
    });

    it.each([{ public: true, token: "" }, { public: false, token: "owner-token" }])(
        "confirms an omitted empty gallery for an authorized caller ($token)",
        async ({ public: isPublic, token }) => {
            const f = fixture(undefined, (url, collection, init) => {
                expect(collection).toBe("trail_assets");
                expect(new Headers(init?.headers).get("Authorization") ?? "").toBe(token);
                expect(url.searchParams.has("share")).toBe(false);
                return page(url, []);
            }, { public: isPublic });
            const response = await f.request(exportQuery, token);
            expect(response.status).toBe(200);
            expect(response.headers.get(header)).toBe("complete");
            expect(await response.json()).toMatchObject({ id: trailId, photos: [] });
            expect(f.transport).toHaveBeenCalledTimes(2);
        },
    );

    it.each([{ query: "share=wrong", status: 403 }, { query: shareQuery, status: 404 }])(
        "does not read assets after parent resolution/access returns $status",
        async ({ query, status }) => {
            const f = fixture({}, undefined, { handle: "@walker@remote.example" });
            const response = await f.request(`${exportQuery}&${query}`, "");
            expect(response.status).toBe(status);
            expect(response.headers.has(header)).toBe(false);
            expect(f.transport).toHaveBeenCalledOnce();
        },
    );

    it("rejects a fields projection before reading the export target", async () => {
        const f = fixture({});
        const response = await f.request(`${exportQuery}&fields=id,photos`);
        expect(response.status).toBe(400);
        expect(response.headers.has(header)).toBe(false);
        expect(await response.json()).toEqual({ message: "photo_inventory_incompatible_fields" });
        expect(f.transport).not.toHaveBeenCalled();
    });

    it.each(["unavailable read", "omitted advertised link", "unexpanded asset", "invalid asset", "other trail"])(
        "does not certify a gallery with %s", async (failure) => {
            const link = photo(0, { trail: trailId });
            const f = fixture(failure === "omitted advertised link" ? { trail_assets_via_trail: [link] } : {}, (url) => {
                if (failure === "unavailable read") return Response.json({ message: "Unavailable" }, { status: 503 });
                if (failure === "omitted advertised link") return page(url, []);
                if (failure === "unexpanded asset") return page(url, [{ ...link, expand: {} }]);
                if (failure === "invalid asset") return page(url, [{ ...link, expand: { asset: { ...link.expand.asset, file: null } } }]);
                return page(url, [{ ...link, trail: "private00000001" }]);
            });
            await expectUnavailable(await f.request(exportQuery));
        },
    );

    it.each(["complete", "truncated", "unavailable"])("handles a %s tail after accepting the first page", async (tail) => {
        const links = Array.from({ length: 501 }, (_, index) => photo(index, { trail: trailId }));
        let pages = 0;
        const f = fixture({ trail_assets_via_trail: [links[0]] }, (url, collection) => {
            expect(collection).toBe("trail_assets");
            if (++pages === 1) return page(url, links);
            expect(url.searchParams.get("filter")).toBe(`(trail = "${trailId}") && id > "${links[499].id}"`);
            if (tail === "unavailable") return Response.json({ message: "Unavailable" }, { status: 503 });
            if (tail === "truncated") return Response.json({ page: 1, perPage: 500, totalPages: 1, totalItems: 1, items: [] });
            return page(url, links);
        });
        const response = await f.request(exportQuery);
        if (tail === "complete") {
            expect(response.headers.get(header)).toBe("complete");
            expect((await response.json()).photos).toEqual(links.map(({ asset }) => `/api/v1/assets/${asset}/file`));
        } else {
            await expectUnavailable(response);
        }
        expect(pages).toBe(2);
    });

    it("still negotiates an ActivityPub response before the export mode", async () => {
        const url = new URL(`https://app.example/api/v1/trail/${trailId}?${exportQuery}&fields=id`);
        const fetchObject = vi.fn(async () => Response.json({ type: "Route" }));
        const response = await GET({
            url, params: { id: trailId }, request: new Request(url, { headers: { Accept: "application/activity+json" } }),
            fetch: fetchObject,
        } as unknown as RequestEvent);
        expect(fetchObject).toHaveBeenCalledExactlyOnceWith(`/api/v1/activitypub/trail/${trailId}`);
        expect(response.headers.get("Content-Type")).toBe("application/activity+json");
        expect(response.headers.has(header)).toBe(false);
        expect(await response.json()).toEqual({ type: "Route" });
    });
});
