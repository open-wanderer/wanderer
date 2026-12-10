import { isIdOnlyDetailQuery, meiliFilterParts } from "#lib/server/category_preference_filter.ts";
import { Collection } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import type { Index, Meilisearch } from "meilisearch";

// Array elements are ANDed and nested arrays are ORed, so the clause is always
// appended as its own top-level element and existing elements are never merged.
type MeiliFilter = string | (string | string[])[] | undefined;

const ACTOR_ID = /^[a-z0-9]{15}$/;

// The attribute that identifies the blockable actor in each index.
const BLOCK_FIELD = new Map([
    ["trails", "author"],
    ["lists", "author"],
    ["actors", "id"],
]);

const blockCache = new WeakMap<RequestEvent, Promise<string[]>>();

// Ids end up inside a filter expression, so one that is not an actor id fails
// the search instead of being dropped: a dropped id would leave that block
// unenforced without anybody noticing.
function assertActorIds(ids: string[]): string[] {
    if (ids.some((id) => !ACTOR_ID.test(id))) {
        throw new Error("A blocked actor id has an unexpected shape");
    }
    return ids;
}

function quotedList(ids: string[]) {
    return `[${ids.map((id) => `'${id}'`).join(", ")}]`;
}

/**
 * Actor ids the signed-in viewer blocks, read once per request. A failed
 * lookup stays cached as a rejection so every search of the request fails
 * instead of falling back to unfiltered results.
 */
export function blockedActorIds(event: RequestEvent): Promise<string[]> {
    if (!event.locals.user) {
        return Promise.resolve([]);
    }

    let ids = blockCache.get(event);
    if (!ids) {
        ids = event.locals.pb
            .collection(Collection.blocks)
            .getFullList<{ blocked: string }>({
                fields: "blocked",
                batch: 1000,
                requestKey: null,
            })
            .then((rows) => assertActorIds(rows.map((row) => row.blocked)));
        blockCache.set(event, ids);
    }

    return ids;
}

export function withBlockedFilter(
    index: string,
    filter: MeiliFilter,
    ids: string[],
): MeiliFilter {
    const field = BLOCK_FIELD.get(index);
    if (!field || !ids.length || isIdOnlyDetailQuery(meiliFilterParts(filter))) {
        return filter;
    }

    const clause = `${field} NOT IN ${quotedList(assertActorIds(ids))}`;
    if (Array.isArray(filter)) {
        return [...filter, clause];
    }
    return typeof filter === "string" && filter.trim() ? [filter, clause] : [clause];
}

/**
 * The actor id a request asks to reveal with `show_blocked`, or undefined when
 * the parameter is missing or is not an actor id.
 */
export function revealedActorId(url: URL): string | undefined {
    const reveal = url.searchParams.get("show_blocked");
    return reveal && ACTOR_ID.test(reveal) ? reveal : undefined;
}

async function exclusions(event: RequestEvent) {
    const ids = await blockedActorIds(event);
    // Revealing one blocked author never widens beyond the viewer's own blocks.
    const reveal = revealedActorId(event.url);
    return reveal ? ids.filter((id) => id !== reveal) : ids;
}

async function scopedOptions<T extends { filter?: MeiliFilter }>(
    event: RequestEvent,
    index: string,
    options: T | undefined,
): Promise<T | undefined> {
    if (!BLOCK_FIELD.has(index)) {
        return options;
    }

    const filter = withBlockedFilter(index, options?.filter, await exclusions(event));
    return filter === options?.filter ? options : ({ ...options, filter } as T);
}

function bound<T extends object>(target: T, prop: string | symbol) {
    const value = Reflect.get(target, prop, target);
    return typeof value === "function" ? value.bind(target) : value;
}

// Index methods that read documents without going through `search`, so the
// block filter cannot be applied to them.
const UNFILTERED_READS = new Set<string | symbol>([
    "searchGet",
    "searchForFacetValues",
    "facetSearch",
    "searchSimilarDocuments",
    "getDocuments",
]);

/**
 * Wraps the Meilisearch client so every trail, list and actor search of the
 * request leaves out the actors the viewer blocks. Index objects reach the
 * caller only through this wrapper, however they were obtained, and the
 * methods that read documents around `search` throw on the blockable indexes.
 * Everything else is forwarded to the real client unchanged.
 */
export function wrapBlockAware(ms: Meilisearch, event: RequestEvent): Meilisearch {
    const guardIndex = (index: Index, uid: string): Index =>
        new Proxy(index, {
            get(target, prop) {
                if (prop === "search") {
                    return async (
                        query: string | null | undefined,
                        options?: { filter?: MeiliFilter },
                        ...rest: unknown[]
                    ) =>
                        (target.search as (...args: unknown[]) => unknown).call(
                            target,
                            query,
                            await scopedOptions(event, uid, options),
                            ...rest,
                        );
                }
                if (BLOCK_FIELD.has(uid) && UNFILTERED_READS.has(prop)) {
                    return () => {
                        throw new Error(`${String(prop)} on the ${uid} index would skip the block filter; use locals.msUnfiltered`);
                    };
                }
                return bound(target, prop);
            },
        });
    const wrapIndex = (uid: string) => guardIndex(ms.index(uid), uid);

    return new Proxy(ms, {
        get(target, prop) {
            if (prop === "index") {
                return wrapIndex;
            }
            if (prop === "getIndex") {
                return async (uid: string) => guardIndex(await target.getIndex(uid), uid);
            }
            if (prop === "getIndexes") {
                return async (...args: Parameters<Meilisearch["getIndexes"]>) => {
                    const response = await target.getIndexes(...args);
                    return { ...response, results: response.results.map((index) => guardIndex(index, index.uid)) };
                };
            }
            if (prop === "multiSearch") {
                return async (
                    params: { queries: { indexUid: string; filter?: MeiliFilter }[] },
                    ...rest: unknown[]
                ) => {
                    const queries = await Promise.all(
                        params.queries.map((query) => scopedOptions(event, query.indexUid, query)),
                    );
                    const unchanged = queries.every((query, i) => query === params.queries[i]);
                    return (target.multiSearch as (...args: unknown[]) => unknown).call(
                        target,
                        unchanged ? params : { ...params, queries },
                        ...rest,
                    );
                };
            }
            return bound(target, prop);
        },
    });
}
