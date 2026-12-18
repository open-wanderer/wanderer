import type { FeedItem } from "#lib/models/feed.ts";

type FeedEntryLike = Pick<FeedItem, "id" | "created"> & {
    expand?: { item?: unknown };
};

/**
 * Appends a page of feed items, leaving out those already shown and those
 * whose item the viewer can no longer read: the feed keeps such rows but
 * returns them without the expanded item.
 */
export function appendFeedItems<T extends FeedEntryLike>(existing: ReadonlyArray<T>, incoming: ReadonlyArray<T>): T[] {
    const seen = new Set(existing.map((item) => item.id));
    const added: T[] = [];
    for (const item of incoming) {
        if (!item.expand?.item || seen.has(item.id)) {
            continue;
        }
        seen.add(item.id);
        added.push(item);
    }
    return [...existing, ...added];
}

/** A calendar day, either in the browser's time zone or in UTC. */
export function dayKey(date: Date, utc: boolean): string {
    return utc
        ? `${date.getUTCFullYear()}-${date.getUTCMonth()}-${date.getUTCDate()}`
        : `${date.getFullYear()}-${date.getMonth()}-${date.getDate()}`;
}

/** The day before date, in the same calendar as dayKey. */
export function previousDay(date: Date, utc: boolean): Date {
    return utc
        ? new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate() - 1))
        : new Date(date.getFullYear(), date.getMonth(), date.getDate() - 1);
}

export type FeedDay<T> = { key: string; date: Date; entries: T[] };

/** Consecutive entries that fall on the same day, in their given order. */
export function groupByDay<T extends Pick<FeedItem, "created">>(entries: ReadonlyArray<T>, utc: boolean): FeedDay<T>[] {
    const groups: FeedDay<T>[] = [];
    for (const entry of entries) {
        const date = new Date(entry.created);
        const key = dayKey(date, utc);
        const last = groups.at(-1);
        if (last?.key === key) {
            last.entries.push(entry);
        } else {
            groups.push({ key, date, entries: [entry] });
        }
    }
    return groups;
}

/** How many of the items were posted on now's day by someone other than actor. */
export function countPostedToday(items: ReadonlyArray<FeedItem>, actor: string, utc: boolean, now: Date = new Date()): number {
    const today = dayKey(now, utc);
    return items.filter(
        (item) => item.expand?.item && item.expand.item.author !== actor && dayKey(new Date(item.created), utc) === today,
    ).length;
}

/** The photos with the chosen cover first and the others in their order. */
export function coverFirst(photos: ReadonlyArray<string> | undefined, cover: number | undefined): string[] {
    const all = [...(photos ?? [])];
    const index = cover ?? 0;
    if (index <= 0 || index >= all.length) {
        return all;
    }
    return [all[index], ...all.slice(0, index), ...all.slice(index + 1)];
}
