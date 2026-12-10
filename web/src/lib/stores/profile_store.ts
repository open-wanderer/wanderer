import type { FeedItem } from "#lib/models/feed.ts";
import type { ListFilter } from "#lib/models/list.ts";
import type { SummitLogFilter } from "#lib/models/summit_log.ts";
import { defaultTrailSearchAttributes, Trail, type TrailFilter, type TrailSearchResult } from "#lib/models/trail.ts";
import { APIError } from "#lib/util/api_util.ts";
import type { Hits } from "meilisearch";
import type { ListResult } from "pocketbase";
import { searchResultToLists } from "./list_store";
import type { ListSearchResult } from "./search_store";
import { searchResultToTrailList } from "./trail_store";
import type { Actor } from "#lib/models/activitypub/actor.ts";
import type { StatisticActivity } from "#lib/models/statistic_activity.ts";

let feed: FeedItem[] = []

function revealQuery(blockedActorId?: string) {
    return blockedActorId ? "?" + new URLSearchParams({ show_blocked: blockedActorId }) : "";
}

export async function profile_show(handle: string, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch) {
    let r = await f('/api/v1/profile/' + handle, {
        method: 'GET',
    })
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const response = await r.json()
    return response;

}

// `showBlocked` is the actor id of a blocked author whose results the page reveals; it only exists on this request.
export async function profile_lists_index(handle: string, filter: ListFilter, page: number = 1, perPage: number = 6, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch, opts?: { showBlocked?: string }) {
    let r = await f(`/api/v1/profile/${handle}/lists${revealQuery(opts?.showBlocked)}`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            q: filter.q,
            options: {
                sort: [`${filter.sort}:${filter.sortOrder == "+" ? "asc" : "desc"}`],
                hitsPerPage: perPage,
                page: page
            }
        }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const result: { page: number, totalPages: number, hits: Hits<ListSearchResult> } = await r.json();

    if (result.hits.length == 0) {
        return { items: [], ...result };
    }

    const resultLists = await searchResultToLists(result.hits)

    return { items: resultLists, ...result };

}


export async function profile_feed_index(handle: string, page: number, perPage: number = 10, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch, opts?: { showBlocked?: string }) {
    let r = await f(`/api/v1/profile/${handle}/feed?` + new URLSearchParams({
        page: page.toString(),
        perPage: perPage.toString(),
        sort: '-created',
        ...(opts?.showBlocked ? { show_blocked: opts.showBlocked } : {})
    }), {
        method: 'GET',
    })
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const fetchedFeed: ListResult<FeedItem> = await r.json()

    const result = page > 1 ? [...feed, ...fetchedFeed.items] : fetchedFeed.items

    feed = result;

    return { ...fetchedFeed, items: result };

}

export async function profile_trails_index(handle: string, filter: TrailFilter, page: number = 1, perPage: number = 1, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch, opts?: { showBlocked?: string }) {
    let r = await f(`/api/v1/profile/${handle}/trails${revealQuery(opts?.showBlocked)}`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            q: filter.q,
            options: {
                attributesToRetrieve: defaultTrailSearchAttributes,
                sort: [`${filter.sort}:${filter.sortOrder == "+" ? "asc" : "desc"}`],
                hitsPerPage: perPage,
                page: page
            }
        }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const result: { page: number, totalPages: number, hits: Hits<TrailSearchResult> } = await r.json();

    if (result.hits.length == 0) {
        return { items: [], ...result };
    }

    const resultTrails: Trail[] = await searchResultToTrailList(result.hits)

    return { items: resultTrails, ...result };

}

export async function profile_stats_index(handle: string, filter: SummitLogFilter, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch, opts?: { showBlocked?: string }) {
    const searchParams = new URLSearchParams({
        expand: "trail.category,trail.subcategory,trail.subcategory.category,author",
        sort: "+date",
    });
    if (filter.startDate) {
        searchParams.set("startDate", filter.startDate);
    }
    if (filter.endDate) {
        searchParams.set("endDate", filter.endDate);
    }
    if (filter.category.length > 0) {
        searchParams.set("category", filter.category.join(","));
    }
    if ((filter.subcategory?.length ?? 0) > 0) {
        searchParams.set("subcategory", filter.subcategory!.join(","));
    }
    if (opts?.showBlocked) {
        searchParams.set("show_blocked", opts.showBlocked);
    }

    const r = await f(`/api/v1/profile/${handle}/stats?` + searchParams, {
        method: 'GET',
        cache: 'no-store',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const result: StatisticActivity[] = await r.json();

    return result;

}

export async function profile_follows_index(handle: string, type: "followers" | "following", page: number, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch, cursor?: string) {
    const r = await f(`/api/v1/profile/${handle}/follows?` + new URLSearchParams({
        type,
        page: page.toString(),
        ...(cursor ? { cursor } : {}),
    }), {
        method: 'GET',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    // Only this page's items; the caller owns the list it appends them to
    const fetchedFollows: ListResult<Actor> & { next?: string } = await r.json();

    return fetchedFollows;
}
