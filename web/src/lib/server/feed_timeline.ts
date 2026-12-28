import type { FeedItem } from "#lib/models/feed.ts";
import { Collection } from "#lib/util/api_util.ts";
import type Client from "pocketbase";

export type TimelineScope = "local" | "connected";

export type TimelinePage = {
    items: FeedItem[];
    /** Pass as `before` to load the next page; null when nothing is left. */
    next: string | null;
};

/**
 * A cursor is the creation time and id of the last item of a page. The id
 * breaks ties between items created in the same millisecond.
 */
export const TIMELINE_CURSOR = /^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(?:\.\d+)?Z)\|([A-Za-z0-9_-]+)$/;

type TimelineRecord = FeedItem["expand"]["item"] & { id: string; created: string; expand?: { log?: TimelineRecord } };

function cursorOf(item: FeedItem): string {
    return `${item.created}|${item.item}`;
}

function cursorFilter(pb: Client, before: string): string {
    const match = TIMELINE_CURSOR.exec(before);
    if (!match) {
        throw new Error(`invalid timeline cursor: ${before}`);
    }
    const [, created, id] = match;
    return pb.filter("(created < {:created} || (created = {:created} && id < {:id}))", { created, id });
}

function newestFirst(a: FeedItem, b: FeedItem): number {
    if (a.created !== b.created) {
        return a.created < b.created ? 1 : -1;
    }
    return a.item < b.item ? 1 : a.item > b.item ? -1 : 0;
}

// Summit logs come from a view that holds only those on public trails, without
// the copies made by someone else's merge. Each row expands to the log itself.
const SOURCES = [
    { type: "trail", collection: Collection.trails, visible: "public = true", expand: "author,category,subcategory" },
    { type: "list", collection: Collection.lists, visible: "public = true", expand: "author" },
    { type: "summit_log", collection: Collection.timeline_summit_logs, visible: "", expand: "log,log.author,log.trail,log.trail.author" },
] as const;

/**
 * The domains of the instances this one follows through its instance actor.
 * Their public content is copied here, so they are the connected instances.
 */
export async function connectedInstanceDomains(pb: Client): Promise<string[]> {
    const instance = await pb.collection(Collection.activitypub_actors).getList(1, 1, {
        filter: 'actor_type = "instance" && is_local = true',
        fields: "id",
        requestKey: null,
    });
    const localInstance = instance.items[0];
    if (!localInstance) {
        return [];
    }
    const follows = await pb.collection(Collection.follows).getFullList({
        filter: pb.filter('follower = {:id} && status = "accepted"', { id: localInstance.id }),
        expand: "followee",
        fields: "expand.followee.domain",
        requestKey: null,
    });
    const domains = follows
        .map((f) => f.expand?.followee?.domain as string | undefined)
        .filter((d): d is string => !!d);
    return [...new Set(domains)].sort();
}

/**
 * PocketBase rejects filters longer than 3500 bytes. The domains get most of
 * that and leave room for the visibility and cursor clauses.
 */
const MAX_DOMAINS_FILTER_BYTES = 3000;

/** The author filters that together cover the scope, one query each per source. */
function authorFilters(pb: Client, scope: TimelineScope, domains: string[]): string[] {
    if (scope === "local") {
        return ["author.is_local = true"];
    }
    const groups: string[] = [];
    for (const domain of domains) {
        const clause = pb.filter("author.domain = {:domain}", { domain });
        const extended = groups.length ? `${groups[groups.length - 1]} || ${clause}` : clause;
        if (groups.length && Buffer.byteLength(extended) <= MAX_DOMAINS_FILTER_BYTES) {
            groups[groups.length - 1] = extended;
        } else {
            groups.push(clause);
        }
    }
    return groups.map((anyDomain) => `author.is_local = false && (${anyDomain})`);
}

/**
 * Public trails, lists and summit logs by local authors or by authors on
 * connected instances, newest first. Each source is read with the viewer's
 * own access rules, then the results are merged on their creation time.
 */
export async function timelinePage(
    pb: Client,
    scope: TimelineScope,
    perPage: number,
    before?: string,
): Promise<TimelinePage> {
    const domains = scope === "connected" ? await connectedInstanceDomains(pb) : [];
    if (scope === "connected" && domains.length === 0) {
        return { items: [], next: null };
    }
    const authors = authorFilters(pb, scope, domains);
    const cursor = before ? " && " + cursorFilter(pb, before) : "";

    const pages = await Promise.all(
        SOURCES.flatMap((source) => authors.map((author) => ({ source, author }))).map(async ({ source, author }) => {
            const page = await pb.collection(source.collection).getList<TimelineRecord>(1, perPage, {
                filter: `${source.visible && source.visible + " && "}${author}${cursor}`,
                sort: "-created,-id",
                expand: source.expand,
                skipTotal: true,
                requestKey: null,
            });
            return { source, page };
        }),
    );

    const merged = pages
        .flatMap(({ source, page }) =>
            page.items.map((record): FeedItem => ({
                id: `${source.type}:${record.id}`,
                actor: "",
                item: record.id,
                type: source.type,
                created: record.created,
                expand: { item: (source.type === "summit_log" && record.expand?.log) || record },
            })),
        )
        .sort(newestFirst);

    const items = merged.slice(0, perPage);
    const exhausted = pages.every(({ page }) => page.items.length < perPage) && merged.length <= perPage;
    const next = exhausted || items.length === 0 ? null : cursorOf(items[items.length - 1]);
    return { items, next };
}
