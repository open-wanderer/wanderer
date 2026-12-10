import type { RequestEvent } from "@sveltejs/kit";
import { Meilisearch } from "meilisearch";
import { describe, expect, it, vi } from "vitest";
import { blockedActorIds, withBlockedFilter, wrapBlockAware } from "./block_filter";

const A = "aaaaaaaaaaaaaaa";
const B = "bbbbbbbbbbbbbbb";
const C = "ccccccccccccccc";

function eventFor(options: {
    blocks?: string[] | Error;
    user?: { id: string } | null;
    url?: string;
} = {}) {
    const { blocks = [A, B], user = { id: "viewer" }, url = "http://localhost/api/v1/search/trails" } = options;
    const getFullList = vi.fn(async (_options: unknown) => {
        if (blocks instanceof Error) throw blocks;
        return blocks.map((blocked) => ({ blocked }));
    });
    const collection = vi.fn((_name: string) => ({ getFullList }));
    const event = {
        url: new URL(url),
        locals: { user, pb: { collection } },
    } as unknown as RequestEvent;
    return { event, getFullList, collection };
}

function fakeClient() {
    const search = vi.fn(async (_q: unknown, _options?: unknown) => ({ hits: [] }));
    const getStats = vi.fn(async () => ({ numberOfDocuments: 3 }));
    const index = vi.fn((_uid: string) => ({ search, getStats }));
    const multiSearch = vi.fn(async (_params: unknown) => ({ results: [] }));
    const health = vi.fn(async () => ({ status: "available" }));
    return { client: { index, multiSearch, health } as unknown as Meilisearch, index, search, getStats, multiSearch, health };
}

describe("withBlockedFilter", () => {
    it("adds a not-in clause on the author for trails and lists and on the id for actors", () => {
        expect(withBlockedFilter("trails", undefined, [A])).toEqual([`author NOT IN ['${A}']`]);
        expect(withBlockedFilter("lists", undefined, [A, B])).toEqual([`author NOT IN ['${A}', '${B}']`]);
        expect(withBlockedFilter("actors", undefined, [A])).toEqual([`id NOT IN ['${A}']`]);
    });

    it("leaves other indexes unchanged", () => {
        expect(withBlockedFilter("waypoints", "public = true", [A])).toBe("public = true");
        expect(withBlockedFilter("trails_x", undefined, [A])).toBeUndefined();
    });

    it("appends one top-level element and keeps nested or-groups intact", () => {
        expect(withBlockedFilter("trails", "public = true", [A])).toEqual(["public = true", `author NOT IN ['${A}']`]);
        const nested = ["a = 1", ["b = 2", "c = 3"]];
        const result = withBlockedFilter("trails", nested, [A]);
        expect(result).toEqual(["a = 1", ["b = 2", "c = 3"], `author NOT IN ['${A}']`]);
        expect(nested).toEqual(["a = 1", ["b = 2", "c = 3"]]);
    });

    it("adds nothing without ids", () => {
        expect(withBlockedFilter("trails", "public = true", [])).toBe("public = true");
        expect(withBlockedFilter("trails", undefined, [])).toBeUndefined();
    });

    it("holds exactly one id for one block", () => {
        expect(withBlockedFilter("trails", undefined, [A])).toEqual([`author NOT IN ['${A}']`]);
    });

    it("leaves id-only detail queries unchanged", () => {
        const filter = [`id IN ['x']`];
        expect(withBlockedFilter("trails", filter, [A])).toBe(filter);
        expect(withBlockedFilter("actors", "id IN ['x', 'y']", [A])).toBe("id IN ['x', 'y']");
    });

    it("skips ids that cannot be actor ids", () => {
        const hostile = [`x'] OR author NOT IN ['`, "SHORT", "AAAAAAAAAAAAAAA", `${A}${A}`, "a b c d e f g h i", A];
        expect(withBlockedFilter("trails", undefined, hostile)).toEqual([`author NOT IN ['${A}']`]);
        expect(withBlockedFilter("trails", "public = true", ["bad id"])).toBe("public = true");
    });
});

describe("wrapBlockAware", () => {
    it("appends the clause and keeps query, sort, limit and offset", async () => {
        const { client, index, search } = fakeClient();
        const { event } = eventFor();
        const wrapped = wrapBlockAware(client, event);

        await wrapped.index("trails").search("alpine", { sort: ["name:asc"], limit: 20, offset: 40, filter: ["public = true", ["a = 1", "b = 2"]] });

        expect(index).toHaveBeenCalledWith("trails");
        expect(search).toHaveBeenCalledOnce();
        expect(search.mock.calls[0]).toEqual(["alpine", {
            sort: ["name:asc"],
            limit: 20,
            offset: 40,
            filter: ["public = true", ["a = 1", "b = 2"], `author NOT IN ['${A}', '${B}']`],
        }]);
    });

    it("filters lists by author and actors by id", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor();
        const wrapped = wrapBlockAware(client, event);

        await wrapped.index("lists").search("", {});
        await wrapped.index("actors").search("bob", { limit: 3 });

        expect((search.mock.calls[0][1] as any).filter).toEqual([`author NOT IN ['${A}', '${B}']`]);
        expect((search.mock.calls[1][1] as any)).toEqual({ limit: 3, filter: [`id NOT IN ['${A}', '${B}']`] });
    });

    it("filters every query of a multi search by its index and keeps other keys", async () => {
        const { client, multiSearch } = fakeClient();
        const { event } = eventFor();
        const wrapped = wrapBlockAware(client, event);
        const wp = { indexUid: "waypoints", q: "x", filter: "a = 1" };

        await wrapped.multiSearch({
            queries: [
                { indexUid: "trails", q: "a", filter: "public = true", limit: 5 },
                { indexUid: "lists", q: "b" },
                { indexUid: "actors", q: "c" },
                wp,
            ],
            federation: { limit: 7 },
        } as any);

        expect(multiSearch.mock.calls[0][0]).toEqual({
            queries: [
                { indexUid: "trails", q: "a", filter: ["public = true", `author NOT IN ['${A}', '${B}']`], limit: 5 },
                { indexUid: "lists", q: "b", filter: [`author NOT IN ['${A}', '${B}']`] },
                { indexUid: "actors", q: "c", filter: [`id NOT IN ['${A}', '${B}']`] },
                wp,
            ],
            federation: { limit: 7 },
        });
    });

    it("passes other index methods and client methods through to the real client", async () => {
        const { client, getStats, health } = fakeClient();
        const { event, getFullList } = eventFor();
        const wrapped = wrapBlockAware(client, event);

        expect(await wrapped.index("trails").getStats()).toEqual({ numberOfDocuments: 3 });
        expect(await wrapped.health()).toEqual({ status: "available" });
        expect(getStats).toHaveBeenCalledOnce();
        expect(health).toHaveBeenCalledOnce();
        expect(getFullList).not.toHaveBeenCalled();
    });

    it("sends other indexes without looking up blocks", async () => {
        const { client, search } = fakeClient();
        const { event, getFullList } = eventFor({ blocks: new Error("down") });
        const wrapped = wrapBlockAware(client, event);
        const options = { filter: "a = 1" };

        await wrapped.index("waypoints").search("x", options);

        expect(search.mock.calls[0][1]).toBe(options);
        expect(getFullList).not.toHaveBeenCalled();
    });

    it("sends the original arguments and never reads blocks when signed out", async () => {
        const { client, search, multiSearch } = fakeClient();
        const { event, getFullList, collection } = eventFor({ user: null });
        const wrapped = wrapBlockAware(client, event);
        const options = { filter: "public = true", limit: 3 };
        const params = { queries: [{ indexUid: "trails", q: "a" }] };

        await wrapped.index("trails").search("a", options);
        await wrapped.multiSearch(params);

        expect(search.mock.calls[0][1]).toBe(options);
        expect(multiSearch.mock.calls[0][0]).toBe(params);
        expect(getFullList).not.toHaveBeenCalled();
        expect(collection).not.toHaveBeenCalled();
    });

    it("sends the original arguments for a viewer without blocks", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor({ blocks: [] });
        const wrapped = wrapBlockAware(client, event);
        const options = { filter: "public = true" };

        await wrapped.index("trails").search("a", options);

        expect(search.mock.calls[0][1]).toBe(options);
    });

    it("lets show_blocked remove only the revealed author the viewer blocks", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor({ url: `http://localhost/api/v1/profile/x/trails?show_blocked=${A}` });
        await wrapBlockAware(client, event).index("trails").search("", { filter: "public = true" });
        expect(search.mock.calls[0][1]).toEqual({ filter: ["public = true", `author NOT IN ['${B}']`] });
    });

    it("ignores show_blocked for an actor the viewer does not block", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor({ url: `http://localhost/api/v1/profile/x/trails?show_blocked=${C}` });
        await wrapBlockAware(client, event).index("trails").search("", {});
        expect(search.mock.calls[0][1]).toEqual({ filter: [`author NOT IN ['${A}', '${B}']`] });
    });

    it("ignores the flag form of show_blocked", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor({ url: "http://localhost/api/v1/search/trails?show_blocked=1" });
        await wrapBlockAware(client, event).index("trails").search("", {});
        expect((search.mock.calls[0][1] as any).filter).toEqual([`author NOT IN ['${A}', '${B}']`]);
    });

    it("ignores show_blocked when signed out", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor({ user: null, url: `http://localhost/x?show_blocked=${A}` });
        const options = {};
        await wrapBlockAware(client, event).index("trails").search("", options);
        expect(search.mock.calls[0][1]).toBe(options);
    });

    it("fails the search when the block lookup fails", async () => {
        const { client, search, multiSearch } = fakeClient();
        const failure = new Error("pocketbase down");
        const { event } = eventFor({ blocks: failure });
        const wrapped = wrapBlockAware(client, event);

        await expect(wrapped.index("trails").search("a", {})).rejects.toBe(failure);
        await expect(wrapped.multiSearch({ queries: [{ indexUid: "lists", q: "a" }] })).rejects.toBe(failure);
        expect(search).not.toHaveBeenCalled();
        expect(multiSearch).not.toHaveBeenCalled();
    });
});

describe("wrapBlockAware over the real client", () => {
    it("sends the filtered body over the wire and keeps the client's private state working", async () => {
        const bodies: unknown[] = [];
        const httpClient = vi.fn(async (url: RequestInfo | URL, init?: RequestInit) => {
            bodies.push({ url: String(url), body: init?.body ? JSON.parse(String(init.body)) : undefined });
            return { hits: [], results: [] };
        });
        const client = new Meilisearch({ host: "http://meili.test", httpClient });
        const { event } = eventFor();
        const wrapped = wrapBlockAware(client, event);

        await wrapped.index("trails").search("alpine", { limit: 2, filter: "public = true" });
        await wrapped.multiSearch({ queries: [{ indexUid: "lists", q: "x" }] });

        expect(bodies).toEqual([
            {
                url: "http://meili.test/indexes/trails/search",
                body: { q: "alpine", limit: 2, filter: ["public = true", `author NOT IN ['${A}', '${B}']`] },
            },
            {
                url: "http://meili.test/multi-search",
                body: { queries: [{ indexUid: "lists", q: "x", filter: [`author NOT IN ['${A}', '${B}']`] }] },
            },
        ]);
    });
});

describe("blockedActorIds", () => {
    it("reads the viewer's blocks once per request across several searches", async () => {
        const { client } = fakeClient();
        const { event, getFullList, collection } = eventFor();
        const wrapped = wrapBlockAware(client, event);

        await Promise.all([
            wrapped.index("trails").search("a", {}),
            wrapped.index("lists").search("b", {}),
            wrapped.multiSearch({ queries: [{ indexUid: "actors", q: "c" }] }),
        ]);
        await wrapped.index("trails").search("d", {});

        expect(getFullList).toHaveBeenCalledOnce();
        expect(collection).toHaveBeenCalledWith("blocks");
        expect(getFullList).toHaveBeenCalledWith({ fields: "blocked", batch: 1000, requestKey: null });
    });

    it("keeps one viewer's blocks away from another request", async () => {
        const first = eventFor({ blocks: [A] });
        const second = eventFor({ blocks: [B], user: { id: "other" } });

        expect(await blockedActorIds(first.event)).toEqual([A]);
        expect(await blockedActorIds(second.event)).toEqual([B]);
        expect(await blockedActorIds(first.event)).toEqual([A]);
        expect(first.getFullList).toHaveBeenCalledOnce();
        expect(second.getFullList).toHaveBeenCalledOnce();
    });

    it("returns no ids for a signed-out request", async () => {
        const { event, getFullList } = eventFor({ user: null });
        expect(await blockedActorIds(event)).toEqual([]);
        expect(getFullList).not.toHaveBeenCalled();
    });

    it("drops values that are not actor ids", async () => {
        const { event } = eventFor({ blocks: [A, "not an id", `${B}'`, B] });
        expect(await blockedActorIds(event)).toEqual([A, B]);
    });
});
