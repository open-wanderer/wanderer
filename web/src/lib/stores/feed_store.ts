import type { FeedItem } from "#lib/models/feed.ts";
import { APIError } from "#lib/util/api_util.ts";
import type { ListResult } from "pocketbase";

type Fetcher = (url: RequestInfo | URL, config?: RequestInit) => Promise<Response>;

const PAGE_SIZE = 10;
// A reload asks for every page shown so far in one request; this bounds that request.
const MAX_RELOAD_PAGES = 50;

let feed: FeedItem[] = []

async function requestFeed(page: number, perPage: number, f: Fetcher): Promise<ListResult<FeedItem>> {
    const r = await f(`/api/v1/feed?` + new URLSearchParams({
        page: page.toString(),
        perPage: perPage.toString(),
        sort: '-created'
    }), {
        method: 'GET',
    })
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    return await r.json()
}

export async function feed_index(page: number, perPage: number = PAGE_SIZE, f: Fetcher = fetch) {
    const fetchedFeed = await requestFeed(page, perPage, f);

    // The feed can shift between two requests, so a later page may repeat an item.
    const known = new Set(feed.map((item) => item.id));
    const result = page > 1
        ? [...feed, ...fetchedFeed.items.filter((item) => !known.has(item.id))]
        : fetchedFeed.items

    feed = result;

    return { ...fetchedFeed, items: result };

}

/**
 * Loads the first `pages` pages again in one request. Page-by-page requests
 * could skip or repeat an item while the feed changes between them. The
 * stored feed is replaced only when the request succeeds.
 */
export async function feed_reload(pages: number, f: Fetcher = fetch): Promise<ListResult<FeedItem>> {
    const covered = Math.min(Math.max(Math.floor(pages) || 1, 1), MAX_RELOAD_PAGES);
    const fetchedFeed = await requestFeed(1, covered * PAGE_SIZE, f);

    feed = fetchedFeed.items;

    return {
        ...fetchedFeed,
        page: covered,
        perPage: PAGE_SIZE,
        totalPages: Math.ceil(fetchedFeed.totalItems / PAGE_SIZE),
    };
}

/** Drops the items whose trail or list was written by the given actor and returns what is left. */
export function feed_remove_author(authorId: string): FeedItem[] {
    feed = feed.filter((item) => item.expand?.item?.author !== authorId);
    return feed;
}
