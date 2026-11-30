import type { RequestEvent } from "@sveltejs/kit";
import PocketBase from "pocketbase";
import { afterEach, describe, expect, it, vi } from "vitest";
import { GET } from "../../routes/api/v1/trail/+server";
import { GET as detailGET } from "../../routes/api/v1/trail/[id]/+server";
import { ownedTrailExportPages } from "./trail_export_store";
import { trail2gpx } from "#lib/util/gpx_util.ts";
import GPX from "#lib/models/gpx/gpx.ts";

vi.mock("$env/dynamic/public", () => ({ env: {} }));
afterEach(() => vi.unstubAllGlobals());
const owner = "ownactor0000001";
const foreign = "otheractor00001";
const trails = [
    { id: "trailhidden0001", author: owner, category: "hiddenclass0001", name: "Hidden own trail", gpx: "", collectionId: "trails", collectionName: "trails", expand: { author: { preferred_username: "owner" } } },
    { id: "trailvisible001", author: owner, category: "", name: "Visible own trail", gpx: "", collectionId: "trails", collectionName: "trails", expand: { author: { preferred_username: "owner" } } },
    { id: "trailforeign001", author: foreign, category: "", name: "Foreign public trail", public: true, gpx: "", collectionId: "trails", collectionName: "trails", expand: { author: { preferred_username: "other" } } },
];

// Real BFF handlers and PocketBase SDK serialize, page, filter and enrich the
// responses. This HTTP fixture only supplies the lower-level PB API, including
// its omitted backrelations; the outer export API is never replaced with data.
function exportFixture({ childFailure = false, photoFailure = 0, photoCount = 1, changeDuringRead = false, fileless = false } = {}) {
    const backendCalls: URL[] = [];
    const detailCalls: URL[] = [];
    let photoReads = 0;
    const backend = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
        const url = new URL(String(input));
        backendCalls.push(url);
        const collection = url.pathname.split("/")[3];
        const filter = url.searchParams.get("filter") ?? "";
        let items: unknown[] = [];
        if (collection === "trails") {
            if (url.pathname.endsWith("/records")) {
                items = trails.filter((trail) => filter.includes(`author = "${trail.author}"`) && !(filter.includes('category != "hiddenclass0001"') && trail.category === "hiddenclass0001"));
            } else return Response.json(structuredClone(trails.find((trail) => url.pathname.endsWith(trail.id))));
        } else if (collection === "user_category_preferences") items = [{ id: "preference", category: "hiddenclass0001", visible: false }];
        else if (collection === "waypoints") {
            if (childFailure) return Response.json({ message: "Child data unavailable" }, { status: 503 });
            if (filter.includes("trailvisible001")) items = [{ id: "waypoint0000001", trail: "trailvisible001", name: "Recorded summit", lat: 47, lon: 8, distance_from_start: 10 }];
        } else if (collection === "trail_assets") {
            expect(new Headers(init?.headers).get("Authorization")).toBe("owner-token");
            expect(filter).toContain('trail = "trailhidden0001"');
            expect(filter).toContain('trail = "trailvisible001"');
            const current = Number(url.searchParams.get("page"));
            const perPage = Number(url.searchParams.get("perPage"));
            if (++photoReads === photoFailure) return Response.json({ message: "Asset links unavailable" }, { status: 503 });
            const moved = changeDuringRead && photoReads > 1;
            const links = Array.from({ length: photoCount }, (_, i) => {
                const number = i + (moved ? 2 : 1);
                const serial = String(number).padStart(10, "0");
                const asset = `asset${serial}`;
                return {
                    id: `links${serial}`, trail: changeDuringRead && number === 502 ? "trailhidden0001" : "trailvisible001", asset,
                    expand: { asset: { id: asset, type: "photo", storage_mode: "copy", collectionId: "assets", file: fileless ? "" : "summit.jpg" } },
                };
            });
            const cursor = filter.match(/ && id > "([a-z0-9]{15})"$/)?.[1];
            const tail = cursor ? links.filter((link) => link.id > cursor) : links;
            items = tail.slice((current - 1) * perPage, current * perPage);
            return Response.json({ page: current, perPage, totalItems: tail.length, totalPages: Math.ceil(tail.length / perPage), items });
        } else if (collection?.endsWith("_assets")) {
            throw new Error("Account ZIP should not need child photo inventory");
        }
        return Response.json({ page: 1, perPage: Number(url.searchParams.get("perPage") ?? 100), totalItems: items.length, totalPages: items.length ? 1 : 0, items: structuredClone(items) });
    });
    const pb = new PocketBase("https://a.example");
    pb.authStore.save("owner-token");
    pb.beforeSend = (url, options) => ({ url, options: { ...options, fetch: backend } });
    const event = (input: RequestInfo | URL, authenticated = true): RequestEvent => {
        const url = new URL(String(input), "https://b.example");
        return { url, request: new Request(url), params: { id: url.pathname.split("/").at(-1) }, locals: { pb, user: authenticated ? { id: "owner-user", actor: owner } : undefined }, fetch: backend } as unknown as RequestEvent;
    };
    const request = async (input: RequestInfo | URL) => {
        const e = event(input);
        if (e.url.pathname === "/api/v1/trail") return GET(e);
        if (e.url.pathname.startsWith("/api/v1/trail/")) { detailCalls.push(e.url); return detailGET(e); }
        throw new Error(`Unexpected export request ${input}`);
    };
    return { backendCalls, detailCalls, event, request };
}

describe("owner export through actual BFF and PocketBase transport", () => {
    it("exports hidden own trails and prevents a caller filter from widening the owner scope", async () => {
        const f = exportFixture();
        const normal = await GET(f.event('/api/v1/trail?photos=false&filter=' + encodeURIComponent(`author = "${owner}"`)));
        expect((await normal.json()).items.map((trail: { id: string }) => trail.id)).toEqual(["trailvisible001"]);
        f.backendCalls.length = 0;
        const exported = [];
        // The client actor/filter is deliberately foreign. The server's
        // authenticated actor must decide ownership independently.
        for await (const page of ownedTrailExportPages(foreign, false, f.request)) exported.push(...page);
        expect(exported.map((trail) => trail.id)).toEqual(["trailhidden0001", "trailvisible001"]);
        const query = f.backendCalls.find((url) => url.pathname === "/api/collections/trails/records")!;
        expect(query.searchParams.get("filter")).toBe(`author = "${owner}"`);
        expect(query.searchParams.get("sort")).toBe("id");
        expect(f.backendCalls.some((url) => url.pathname.includes("preferences"))).toBe(false);
        expect((await GET(f.event("/api/v1/trail?export=owned", false))).status).toBe(401);
        const large = await GET(f.event("/api/v1/trail?export=owned&photos=false&perPage=1000"));
        expect(large.status).toBe(200);
        expect(f.backendCalls.filter((url) => url.pathname.endsWith("/trails/records")).at(-1)?.searchParams.get("perPage")).toBe("100");
    });

    it("writes metadata-only GPX without a photo/detail fallback for PB's missing child expands", async () => {
        const f = exportFixture();
        vi.stubGlobal("fetch", f.request);
        const names: string[] = [];
        for await (const page of ownedTrailExportPages(owner, false, f.request)) {
            for (const trail of page) {
                // Both native PB records omitted waypoints. The BFF must prove
                // emptiness or recover actual children before GPX generation.
                trail.expand!.gpx_data = "";
                const parsed = GPX.parse(await trail2gpx(trail));
                expect(parsed).not.toBeInstanceOf(Error);
                names.push((parsed as GPX).metadata!.name!);
                expect(f.detailCalls).toEqual([]);
                expect(f.backendCalls.some((url) => url.pathname.includes("_assets") || (url.searchParams.get("expand") ?? "").includes("_assets"))).toBe(false);
                if (trail.id === "trailvisible001") expect((parsed as GPX).wpt?.[0].name).toBe("Recorded summit");
                else expect((parsed as GPX).wpt?.length ?? 0).toBe(0);
            }
        }
        expect(names).toEqual(["Hidden own trail", "Visible own trail"]);
        expect(f.detailCalls).toEqual([]);
        expect(f.backendCalls.some((url) => url.pathname.includes("_assets") || (url.searchParams.get("expand") ?? "").includes("_assets"))).toBe(false);
    });

    it("confirms empty and non-empty direct photo inventories without requiring child photos", async () => {
        const f = exportFixture();
        const pages = [];
        for await (const page of ownedTrailExportPages(owner, true, f.request)) pages.push(...page);
        const query = f.backendCalls.find((url) => url.pathname === "/api/collections/trails/records")!;
        expect(query.searchParams.get("expand")).toContain("trail_assets_via_trail.asset");
        expect(query.searchParams.get("expand")).not.toContain("waypoint_assets");
        expect(query.searchParams.get("expand")).not.toContain("summit_log_assets");
        expect(pages[0].expand?.trail_assets_via_trail).toEqual([]);
        expect(pages[0].photos).toEqual([]);
        expect(pages[1].photos).toEqual(["/api/v1/files/assets/asset0000000001/summit.jpg"]);
        expect(pages[1].expand?.waypoints_via_trail?.[0].name).toBe("Recorded summit");
        expect(f.backendCalls.filter((url) => url.pathname.includes("_assets/records")).map((url) => url.pathname)).toEqual(["/api/collections/trail_assets/records"]);
    });

    it("returns a typed error instead of a partial-looking photo export, but permits metadata-only export", async () => {
        const f = exportFixture({ photoFailure: 1 });
        await expect(ownedTrailExportPages(owner, true, f.request).next()).rejects.toMatchObject({
            status: 503, message: "asset_inventory_unavailable",
        });
        expect(f.backendCalls.filter((url) => url.pathname.endsWith("/trail_assets/records"))).toHaveLength(1);
        f.backendCalls.length = 0;
        await expect(ownedTrailExportPages(owner, false, f.request).next()).resolves.toMatchObject({
            value: [{ id: "trailhidden0001" }, { id: "trailvisible001" }],
        });
        expect(f.backendCalls.every((url) => !url.pathname.includes("_assets"))).toBe(true);
    });

    it("checks every page of a large owner inventory and rejects an outage after a valid page", async () => {
        const f = exportFixture({ photoCount: 1001 });
        const { value } = await ownedTrailExportPages(owner, true, f.request).next();
        expect(value[1].photos).toHaveLength(1001);
        expect(value[1].photos.at(-1)).toBe("/api/v1/files/assets/asset0000001001/summit.jpg");
        expect(f.backendCalls.filter((url) => url.pathname.endsWith("/trail_assets/records")).map((url) => url.searchParams.get("page"))).toEqual(["1", "1", "1"]);
        const failed = exportFixture({ photoCount: 1001, photoFailure: 2 });
        await expect(ownedTrailExportPages(owner, true, failed.request).next()).rejects.toMatchObject({
            status: 503, message: "asset_inventory_unavailable",
        });
    });

    it("preserves the continuously visible link across a shifted boundary and applies the cursor to both owner trails", async () => {
        const f = exportFixture({ photoCount: 501, changeDuringRead: true });
        const { value } = await ownedTrailExportPages(owner, true, f.request).next();
        expect(value[0].photos).toEqual(["/api/v1/files/assets/asset0000000502/summit.jpg"]);
        expect(value[1].photos).toHaveLength(501);
        expect(value[1].photos.at(-1)).toBe("/api/v1/files/assets/asset0000000501/summit.jpg");
        const [first, second] = f.backendCalls.filter((url) => url.pathname.endsWith("/trail_assets/records"));
        expect(first.searchParams.get("filter")).toBe('trail = "trailhidden0001" || trail = "trailvisible001"');
        expect(second.searchParams.get("page")).toBe("1");
        expect(second.searchParams.get("sort")).toBe("id");
        expect(second.searchParams.get("filter")).toBe('(trail = "trailhidden0001" || trail = "trailvisible001") && id > "links0000000500"');
    });

    it("preserves an explicitly fileless copy in the owner list for per-file download reporting", async () => {
        const f = exportFixture({ fileless: true });
        const response = await GET(f.event("/api/v1/trail?export=owned&photos=true"));
        expect(response.status).toBe(200);
        expect((await response.json()).items[1]).toMatchObject({
            photos: ["/api/v1/assets/asset0000000001/file"],
            expand: { trail_assets_via_trail: [{ asset: "asset0000000001", expand: { asset: { file: "", storage_mode: "copy" } } }] },
        });
    });

    it("fails instead of exporting incomplete metadata when the child proof is unavailable", async () => {
        const f = exportFixture({ childFailure: true });
        const response = await GET(f.event("/api/v1/trail?export=owned&photos=false"));
        expect(response.status).toBe(503);
        expect(f.detailCalls).toEqual([]);
    });
});
