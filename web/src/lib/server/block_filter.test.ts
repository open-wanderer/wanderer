import type { RequestEvent } from "@sveltejs/kit";
import { Meilisearch } from "meilisearch";
import { describe, expect, it, vi } from "vitest";
import { blockedActorIds, revealedActorId, withBlockedFilter, wrapBlockAware } from "./block_filter";
import { isIdOnlyDetailQuery } from "./category_preference_filter";

const A = "aaaaaaaaaaaaaaa";
const B = "bbbbbbbbbbbbbbb";
const C = "ccccccccccccccc";

function blockOn(actor: string) {
    return { id: `block${actor.slice(0, 3)}`, created: "2026-12-01 10:00:00.000Z" };
}

function eventFor(options: {
    blocks?: string[] | Error;
    user?: { id: string } | null;
    url?: string;
} = {}) {
    const { blocks = [A, B], user = { id: "viewer" }, url = "http://localhost/api/v1/search/trails" } = options;
    const getFullList = vi.fn(async (_options: unknown) => {
        if (blocks instanceof Error) throw blocks;
        return blocks.map((blocked) => ({ ...blockOn(blocked), blocked }));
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
    const searchGet = vi.fn(async () => ({ hits: ["unfiltered"] }));
    const searchForFacetValues = vi.fn(async () => ({ facetHits: [] }));
    const searchSimilarDocuments = vi.fn(async () => ({ hits: ["unfiltered"] }));
    const getDocuments = vi.fn(async () => ({ results: ["unfiltered"] }));
    const makeIndex = (uid: string) => ({ uid, search, getStats, searchGet, searchForFacetValues, searchSimilarDocuments, getDocuments });
    const index = vi.fn(makeIndex);
    const getIndex = vi.fn(async (uid: string) => makeIndex(uid));
    const getIndexes = vi.fn(async () => ({ results: ["trails", "lists", "actors", "waypoints"].map(makeIndex), total: 4 }));
    const getRawIndex = vi.fn(async (uid: string) => ({ uid, createdAt: "", updatedAt: "" }));
    const multiSearch = vi.fn(async (_params: unknown) => ({ results: [] }));
    const health = vi.fn(async () => ({ status: "available" }));
    return {
        client: { index, getIndex, getIndexes, getRawIndex, multiSearch, health } as unknown as Meilisearch,
        index, getIndex, getIndexes, getRawIndex, search, getStats, multiSearch, health,
        reads: { searchGet, searchForFacetValues, searchSimilarDocuments, getDocuments },
    };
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

    it.each([`x'] OR author NOT IN ['`, "SHORT", "AAAAAAAAAAAAAAA", `${A}${A}`, "a b c d e f g h i"])(
        "fails for the id %j that cannot be an actor id instead of leaving it out",
        (hostile) => {
            expect(() => withBlockedFilter("trails", undefined, [A, hostile])).toThrow();
            expect(() => withBlockedFilter("lists", "public = true", [hostile])).toThrow();
            expect(() => withBlockedFilter("actors", undefined, [hostile])).toThrow();
        },
    );

    it("does not look at ids for an index it does not filter", () => {
        expect(withBlockedFilter("waypoints", "public = true", ["bad id"])).toBe("public = true");
    });

    it("filters a part that only contains an id list", () => {
        for (const part of [`author = 'x' OR id IN ['x']`, `subcategory.id IN ['x']`, `id IN ['x'] OR author = 'y'`, `id IN ['x'] AND public = true`, `id IN ['x'] OR id IN ['y']`]) {
            expect(withBlockedFilter("trails", [part], [A])).toEqual([part, `author NOT IN ['${A}']`]);
        }
    });

    it("leaves a detail query of several id lists unchanged", () => {
        const filter = [`id IN ['aaaaaaaaaaaaaaa','bbbbbbbbbbbbbbb']`, `  id in ['c']  `];
        expect(withBlockedFilter("trails", filter, [A])).toBe(filter);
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

describe("revealedActorId", () => {
    it.each([
        [`http://x/?show_blocked=${A}`, A],
        ["http://x/?show_blocked=1", undefined],
        ["http://x/?show_blocked=", undefined],
        ["http://x/", undefined],
        [`http://x/?show_blocked=${A}${A}`, undefined],
        ["http://x/?show_blocked=AAAAAAAAAAAAAAA", undefined],
    ])("%s reveals %s", (url, expected) => {
        expect(revealedActorId(new URL(url))).toBe(expected);
    });
});

describe("isIdOnlyDetailQuery", () => {
    it("accepts only parts that are one id list", () => {
        expect(isIdOnlyDetailQuery([`id IN ['a','b']`])).toBe(true);
        expect(isIdOnlyDetailQuery([`id IN ['a']`, `ID in ['b']`])).toBe(true);
        expect(isIdOnlyDetailQuery([])).toBe(false);
        expect(isIdOnlyDetailQuery([`id IN ['a']`, "public = true"])).toBe(false);
        expect(isIdOnlyDetailQuery([`author = 'x' OR id IN ['a']`])).toBe(false);
        expect(isIdOnlyDetailQuery([`subcategory.id IN ['a']`])).toBe(false);
        expect(isIdOnlyDetailQuery([`category_id IN ['a']`])).toBe(false);
    });
});

describe("wrapBlockAware index access beyond search", () => {
    const blockable = ["trails", "lists", "actors"];

    it.each(blockable)("filters the search of an index obtained with getIndex(%s)", async (uid) => {
        const { client, search } = fakeClient();
        const { event } = eventFor();

        const index = await wrapBlockAware(client, event).getIndex(uid);
        await index.search("a", {});

        const field = uid === "actors" ? "id" : "author";
        expect((search.mock.calls[0][1] as any).filter).toEqual([`${field} NOT IN ['${A}', '${B}']`]);
    });

    it("filters the search of every index getIndexes returns", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor();

        const { results, total } = await wrapBlockAware(client, event).getIndexes();
        expect(total).toBe(4);
        for (const index of results) {
            await index.search("a", {});
        }

        expect(search.mock.calls.map((call) => (call[1] as any)?.filter)).toEqual([
            [`author NOT IN ['${A}', '${B}']`],
            [`author NOT IN ['${A}', '${B}']`],
            [`id NOT IN ['${A}', '${B}']`],
            undefined,
        ]);
    });

    it("forwards getRawIndex, which only carries index metadata", async () => {
        const { client, getRawIndex } = fakeClient();
        const { event } = eventFor();

        expect(await wrapBlockAware(client, event).getRawIndex("trails")).toEqual({ uid: "trails", createdAt: "", updatedAt: "" });
        expect(getRawIndex).toHaveBeenCalledOnce();
    });

    it.each(["searchGet", "searchForFacetValues", "facetSearch", "searchSimilarDocuments", "getDocuments"])(
        "throws for %s on the trails, lists and actors indexes, however the index was obtained",
        async (method) => {
            const { client, reads } = fakeClient();
            const { event } = eventFor();
            const wrapped = wrapBlockAware(client, event);

            for (const uid of blockable) {
                const indexes = [wrapped.index(uid), await wrapped.getIndex(uid)] as unknown as Record<string, () => unknown>[];
                for (const index of indexes) {
                    expect(() => index[method]()).toThrow("would skip the block filter");
                }
            }
            for (const read of Object.values(reads)) {
                expect(read).not.toHaveBeenCalled();
            }
        },
    );

    it("leaves those methods alone on indexes that hold nothing blockable", async () => {
        const { client, reads } = fakeClient();
        const { event } = eventFor();
        const wrapped = wrapBlockAware(client, event);

        await (wrapped.index("waypoints") as any).getDocuments();
        await (wrapped.index("waypoints") as any).searchGet("a");

        expect(reads.getDocuments).toHaveBeenCalledOnce();
        expect(reads.searchGet).toHaveBeenCalledOnce();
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
        expect(getFullList).toHaveBeenCalledWith({ fields: "id,blocked,created", batch: 1000, requestKey: null });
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

    it.each(["not an id", `${B}'`])("rejects instead of dropping the value %j that is not an actor id", async (bad) => {
        const { event } = eventFor({ blocks: [A, bad, B] });
        await expect(blockedActorIds(event)).rejects.toThrow("unexpected shape");
    });

    it("fails every search of the request when a block id has an unexpected shape", async () => {
        const { client, search, multiSearch } = fakeClient();
        const { event } = eventFor({ blocks: [A, "bad id"] });
        const wrapped = wrapBlockAware(client, event);

        await expect(wrapped.index("trails").search("a", {})).rejects.toThrow("unexpected shape");
        await expect(wrapped.multiSearch({ queries: [{ indexUid: "actors", q: "a" }] })).rejects.toThrow("unexpected shape");
        expect(search).not.toHaveBeenCalled();
        expect(multiSearch).not.toHaveBeenCalled();
    });
});

describe("wrapBlockAware stamping", () => {
    const revealA = `http://localhost/api/v1/profile/x/trails?show_blocked=${A}`;

    it("marks the hits of a revealed blocked author and leaves the others, the order and the totals alone", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor({ url: revealA });
        const response = {
            hits: [{ id: "1", author: C }, { id: "2", author: A, name: "n" }, { id: "3", author: C }, { id: "4", author: A }],
            page: 2,
            hitsPerPage: 4,
            totalHits: 40,
            totalPages: 10,
            query: "q",
        };
        search.mockResolvedValueOnce(response as never);

        const result = (await wrapBlockAware(client, event).index("trails").search("q", {})) as unknown as Omit<
            typeof response,
            "hits"
        > & { hits: { id: string; author: string; name?: string; viewer_block?: unknown }[] };

        expect(result.hits.map((hit) => hit.id)).toEqual(["1", "2", "3", "4"]);
        expect(result.hits.map((hit) => hit.viewer_block)).toEqual([undefined, blockOn(A), undefined, blockOn(A)]);
        expect(result.hits[1]).toMatchObject({ name: "n", author: A });
        expect({ ...result, hits: undefined }).toEqual({ ...response, hits: undefined });
    });

    it("marks list hits too and never the actor index", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor({ url: revealA });
        search.mockResolvedValueOnce({ hits: [{ id: "l", author: A }] } as never);
        search.mockResolvedValueOnce({ hits: [{ id: A, author: A }] } as never);
        const wrapped = wrapBlockAware(client, event);

        const lists = (await wrapped.index("lists").search("", {})) as { hits: { viewer_block?: unknown }[] };
        const actors = (await wrapped.index("actors").search("", {})) as { hits: { viewer_block?: unknown }[] };

        expect(lists.hits[0].viewer_block).toEqual(blockOn(A));
        expect(actors.hits[0]).not.toHaveProperty("viewer_block");
    });

    it("stamps each query of a multi search by its own index", async () => {
        const { client, multiSearch } = fakeClient();
        const { event } = eventFor({ url: revealA });
        multiSearch.mockResolvedValueOnce({
            results: [
                { indexUid: "trails", hits: [{ id: "t", author: A }], estimatedTotalHits: 1 },
                { indexUid: "actors", hits: [{ id: A, author: A }] },
                { indexUid: "lists", hits: [{ id: "l", author: C }] },
            ],
        } as never);

        const response = (await wrapBlockAware(client, event).multiSearch({
            queries: [
                { indexUid: "trails", q: "" },
                { indexUid: "actors", q: "" },
                { indexUid: "lists", q: "" },
            ],
        })) as { results: { hits: { viewer_block?: unknown }[]; estimatedTotalHits?: number }[] };

        expect(response.results[0].hits[0].viewer_block).toEqual(blockOn(A));
        expect(response.results[0].estimatedTotalHits).toBe(1);
        expect(response.results[1].hits[0]).not.toHaveProperty("viewer_block");
        expect(response.results[2].hits[0]).not.toHaveProperty("viewer_block");
    });

    it("stamps the hits of a federated multi search by the index each hit names", async () => {
        const { client, multiSearch } = fakeClient();
        const { event } = eventFor({ url: revealA });
        multiSearch.mockResolvedValueOnce({
            hits: [
                { id: "t", author: A, _federation: { indexUid: "trails" } },
                { id: A, author: A, _federation: { indexUid: "actors" } },
            ],
            estimatedTotalHits: 2,
        } as never);

        const response = (await wrapBlockAware(client, event).multiSearch({
            queries: [{ indexUid: "trails", q: "" }, { indexUid: "actors", q: "" }],
            federation: {},
        } as never)) as { hits: { viewer_block?: unknown }[]; estimatedTotalHits: number };

        expect(response.hits[0].viewer_block).toEqual(blockOn(A));
        expect(response.hits[1]).not.toHaveProperty("viewer_block");
        expect(response.estimatedTotalHits).toBe(2);
    });

    it("passes hits without an author through unchanged", async () => {
        const { client, search } = fakeClient();
        const { event } = eventFor({ url: revealA });
        const response = { hits: [{ id: "cluster", count: 3 }] };
        search.mockResolvedValueOnce(response as never);

        expect(await wrapBlockAware(client, event).index("trails").search("", {})).toBe(response);
    });

    it("returns the real response object for a viewer without blocks and for a signed-out request", async () => {
        const response = { hits: [{ id: "t", author: A }] };
        for (const options of [{ blocks: [] }, { user: null }]) {
            const { client, search } = fakeClient();
            const { event } = eventFor({ ...options, url: revealA });
            search.mockResolvedValueOnce(response as never);

            expect(await wrapBlockAware(client, event).index("trails").search("", {})).toBe(response);
        }
    });

    it("reads no blocks for a search of an index that is never stamped", async () => {
        const { client } = fakeClient();
        const { event, getFullList } = eventFor();

        await wrapBlockAware(client, event).index("waypoints").search("", {});
        await wrapBlockAware(client, event).multiSearch({ queries: [{ indexUid: "waypoints", q: "" }] });

        expect(getFullList).not.toHaveBeenCalled();
    });
});
