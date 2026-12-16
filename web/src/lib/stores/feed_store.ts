import type { Actor } from "#lib/models/activitypub/actor.ts";
import type { FeedItem } from "#lib/models/feed.ts";
import { APIError } from "#lib/util/api_util.ts";
import type { ListResult } from "pocketbase";

type Fetch = (url: RequestInfo | URL, config?: RequestInit) => Promise<Response>;

export type FeedTimelineScope = "local" | "connected";

export type PersonSuggestion = {
    actor: Actor;
    publicTrails: number;
};

export type FeedTimelinePage = {
    items: FeedItem[];
    next: string | null;
};

/** One page of the signed-in user's feed: their own posts and those of people they follow. */
export async function feed_index(page: number, perPage: number = 10, f: Fetch = fetch): Promise<ListResult<FeedItem>> {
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

    return r.json();
}

/** One page of public posts from this instance or from the instances it is connected to. */
export async function feed_timeline(scope: FeedTimelineScope, before: string | null, perPage: number = 10, f: Fetch = fetch): Promise<FeedTimelinePage> {
    const params = new URLSearchParams({ scope, perPage: perPage.toString() });
    if (before) {
        params.set("before", before);
    }
    const r = await f(`/api/v1/feed/timeline?` + params, { method: 'GET' });
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    return r.json();
}

/** People on this instance whom the signed-in user might follow. */
export async function feed_people(f: Fetch = fetch): Promise<PersonSuggestion[]> {
    const r = await f("/api/v1/feed/people", { method: 'GET' });
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    return r.json();
}
