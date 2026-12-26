import type { Actor } from "#lib/models/activitypub/actor.ts";
import type { ViewerBlock } from "#lib/models/block.ts";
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

// Indexes whose hits carry the viewer's block on their author.
const STAMPED_INDEXES = new Set(["trails", "lists"]);

const blockCache = new WeakMap<RequestEvent, Promise<Map<string, ViewerBlock>>>();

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
 * The signed-in viewer's blocks by blocked actor id, read once per request. A
 * failed lookup stays cached as a rejection so every search of the request
 * fails instead of falling back to unfiltered results.
 */
function viewerBlocks(event: RequestEvent): Promise<Map<string, ViewerBlock>> {
    if (!event.locals.user) {
        return Promise.resolve(new Map());
    }

    let blocks = blockCache.get(event);
    if (!blocks) {
        blocks = event.locals.pb
            .collection(Collection.blocks)
            .getFullList<{ id: string; blocked: string; created: string }>({
                fields: "id,blocked,created",
                batch: 1000,
                requestKey: null,
            })
            .then((rows) => {
                assertActorIds(rows.map((row) => row.blocked));
                return new Map(rows.map((row) => [row.blocked, { id: row.id, created: row.created }]));
            });
        blockCache.set(event, blocks);
    }

    return blocks;
}

/**
 * Actor ids the signed-in viewer blocks, read once per request.
 */
export async function blockedActorIds(event: RequestEvent): Promise<string[]> {
    return [...(await viewerBlocks(event)).keys()];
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

/**
 * Whether a remote profile's collections may be forwarded to the viewer. The
 * decision reads only the profile owner's local actor row: the ids inside the
 * other instance's rows are its own and say nothing about the viewer's blocks.
 */
export function remoteProfileGate(
    event: RequestEvent,
    actor: Actor,
): "closed" | "revealed" | "open" {
    if (!actor.viewer_block) {
        return "open";
    }
    return revealedActorId(event.url) === actor.id ? "revealed" : "closed";
}

/**
 * Removes viewer_block, at any depth, from what another instance sent, and
 * returns the same value. Only this server says what the viewer blocked: the
 * other instance's field names a block the viewer does not have, with an id
 * that would end up in the path of the unblock request.
 */
export function dropViewerBlocks<T>(payload: T): T {
    // A loop, not recursion: the other instance decides how deep this nests.
    const pending: unknown[] = [payload];
    while (pending.length) {
        const value = pending.pop();
        if (!value || typeof value !== "object") {
            continue;
        }
        delete (value as { viewer_block?: unknown }).viewer_block;
        for (const child of Object.values(value)) {
            pending.push(child);
        }
    }
    return payload;
}

/**
 * The answer Meilisearch gives for a query that matches nothing, in the
 * paginated or the offset shape depending on how the page was asked for.
 */
export function emptySearchResponse(
    query: string | null | undefined,
    options?: { page?: number; hitsPerPage?: number; limit?: number; offset?: number },
) {
    const base = { hits: [], query: query ?? "", processingTimeMs: 0 };
    if (options?.page !== undefined || options?.hitsPerPage !== undefined) {
        return {
            ...base,
            hitsPerPage: options.hitsPerPage ?? 20,
            page: options.page ?? 1,
            totalHits: 0,
            totalPages: 0,
        };
    }
    return {
        ...base,
        limit: options?.limit ?? 20,
        offset: options?.offset ?? 0,
        estimatedTotalHits: 0,
    };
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

// Hits keep their position and every other field of the response stays as it
// came back; only hits whose author the viewer blocked gain the field.
function stampHits<R>(
    response: R,
    blocks: Map<string, ViewerBlock>,
    indexOf: (hit: Record<string, unknown>) => string | undefined,
): R {
    const hits = (response as { hits?: unknown } | undefined)?.hits;
    if (!blocks.size || !Array.isArray(hits)) {
        return response;
    }

    let changed = false;
    const stamped = hits.map((hit: Record<string, unknown>) => {
        const index = indexOf(hit);
        const block =
            index && STAMPED_INDEXES.has(index) && typeof hit?.author === "string"
                ? blocks.get(hit.author)
                : undefined;
        if (!block) {
            return hit;
        }
        changed = true;
        return { ...hit, viewer_block: block };
    });
    return changed ? { ...response, hits: stamped } : response;
}

function stampMultiSearch(
    response: unknown,
    queries: { indexUid: string }[],
    blocks: Map<string, ViewerBlock>,
) {
    const { results } = (response ?? {}) as { results?: unknown[] };
    // A federated answer is one merged list whose hits name their own index.
    const merged = stampHits(response, blocks, (hit) => {
        const federation = hit?._federation as { indexUid?: string } | undefined;
        return federation?.indexUid;
    });
    if (!Array.isArray(results) || !blocks.size) {
        return merged;
    }

    const stamped = results.map((result, i) =>
        stampHits(result, blocks, () => queries[i]?.indexUid),
    );
    return stamped.every((result, i) => result === results[i])
        ? merged
        : { ...(merged as object), results: stamped };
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
                    ) => {
                        const response = await (target.search as (...args: unknown[]) => Promise<unknown>).call(
                            target,
                            query,
                            await scopedOptions(event, uid, options),
                            ...rest,
                        );
                        if (!STAMPED_INDEXES.has(uid)) {
                            return response;
                        }
                        return stampHits(response, await viewerBlocks(event), () => uid);
                    };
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
                    const response = await (target.multiSearch as (...args: unknown[]) => Promise<unknown>).call(
                        target,
                        unchanged ? params : { ...params, queries },
                        ...rest,
                    );
                    if (!params.queries.some((query) => STAMPED_INDEXES.has(query.indexUid))) {
                        return response;
                    }
                    return stampMultiSearch(response, params.queries, await viewerBlocks(event));
                };
            }
            return bound(target, prop);
        },
    });
}
