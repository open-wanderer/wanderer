import type { FeedItem } from "#lib/models/feed.ts";
import type { Trail } from "#lib/models/trail.ts";
import { appendFeedItems } from "#lib/util/feed_util.ts";

export type FeedPage = { items: FeedItem[]; done: boolean };

/**
 * One feed shown page by page. `fetchNext` returns the page after the last one
 * it returned and keeps its own page number or cursor.
 */
export class FeedPager {
    items: FeedItem[] = $state([]);
    loaded = $state(false);
    loading = $state(false);
    failed = $state(false);
    done = $state(false);

    #fetchNext: () => Promise<FeedPage>;

    constructor(fetchNext: () => Promise<FeedPage>, first?: FeedPage) {
        this.#fetchNext = fetchNext;
        if (first) {
            this.items = appendFeedItems([], first.items);
            this.done = first.done;
            this.loaded = true;
        }
    }

    async loadMore() {
        if (this.loading || this.done) {
            return;
        }
        this.loading = true;
        this.failed = false;
        try {
            const page = await this.#fetchNext();
            this.items = appendFeedItems(this.items, page.items);
            this.done = page.done;
        } catch (e) {
            console.error(e);
            this.failed = true;
        } finally {
            this.loaded = true;
            this.loading = false;
        }
    }

    /** Drops the trail and the summit logs of it. */
    removeTrail(trailId: string) {
        this.items = this.items.filter(
            (entry) =>
                !(entry.type === "trail" && entry.item === trailId) &&
                !(entry.type === "summit_log" && (entry.expand.item as { trail?: string }).trail === trailId),
        );
    }

    /** Shows the changed trail, or drops it when this feed lists public posts only and it is no longer public. */
    updateTrail(trail: Trail, publicOnly = false) {
        this.items = this.items.flatMap((entry) => {
            if (entry.type !== "trail" || entry.item !== trail.id) {
                return [entry];
            }
            if (publicOnly && !trail.public) {
                return [];
            }
            return [{ ...entry, expand: { ...entry.expand, item: trail } }];
        });
    }
}
