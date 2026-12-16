import type { FeedItem } from "#lib/models/feed.ts";
import { describe, expect, it } from "vitest";
import { appendFeedItems, countPostedToday, coverFirst, dayKey, groupByDay, previousDay } from "./feed_util";

function entry(id: string, created = "2026-12-16T10:00:00Z", author = "other", withItem = true): FeedItem {
    return {
        id,
        actor: "",
        item: id,
        type: "trail",
        created,
        expand: withItem ? { item: { author } as never } : ({} as never),
    };
}

describe("appendFeedItems", () => {
    it("leaves out items already shown and repeats within the page", () => {
        const result = appendFeedItems([entry("a"), entry("b")], [entry("b"), entry("c"), entry("c")]);
        expect(result.map((i) => i.id)).toEqual(["a", "b", "c"]);
    });

    it("leaves out items without an expanded item", () => {
        const missing = { ...entry("x"), expand: undefined } as unknown as FeedItem;
        const result = appendFeedItems([], [entry("a"), entry("b", undefined, undefined, false), missing]);
        expect(result.map((i) => i.id)).toEqual(["a"]);
    });

    it("leaves the existing array untouched", () => {
        const existing = [entry("a")];
        appendFeedItems(existing, [entry("b")]);
        expect(existing.map((i) => i.id)).toEqual(["a"]);
    });
});

describe("groupByDay", () => {
    const entries = [
        entry("a", "2026-12-16T09:00:00Z"),
        entry("b", "2026-12-16T00:30:00Z"),
        entry("c", "2026-12-15T23:30:00Z"),
    ];

    it("groups consecutive entries of the same UTC day", () => {
        const days = groupByDay(entries, true);
        expect(days.map((d) => d.entries.map((e) => e.id))).toEqual([["a", "b"], ["c"]]);
        expect(days[0].key).toBe(dayKey(new Date("2026-12-16T12:00:00Z"), true));
    });

    it("handles no entries", () => {
        expect(groupByDay([], true)).toEqual([]);
    });
});

describe("previousDay", () => {
    it("steps back across a month boundary in UTC", () => {
        const day = previousDay(new Date("2026-12-01T05:00:00Z"), true);
        expect(dayKey(day, true)).toBe(dayKey(new Date("2026-11-30T12:00:00Z"), true));
    });
});

describe("countPostedToday", () => {
    it("counts today's items by others that have an item", () => {
        const now = new Date();
        const today = now.toISOString();
        const old = new Date(now.getTime() - 3 * 24 * 60 * 60 * 1000).toISOString();
        const items = [
            entry("a", today, "other"),
            entry("b", today, "me"),
            entry("c", old, "other"),
            entry("d", today, "other", false),
        ];
        expect(countPostedToday(items, "me", false, now)).toBe(1);
        expect(countPostedToday(items, "me", true, now)).toBe(1);
    });
});

describe("coverFirst", () => {
    it("moves the chosen cover to the front", () => {
        expect(coverFirst(["a", "b", "c", "d"], 2)).toEqual(["c", "a", "b", "d"]);
    });

    it("keeps the order for the first photo, an unset or out-of-range cover", () => {
        expect(coverFirst(["a", "b"], 0)).toEqual(["a", "b"]);
        expect(coverFirst(["a", "b"], undefined)).toEqual(["a", "b"]);
        expect(coverFirst(["a", "b"], 5)).toEqual(["a", "b"]);
    });

    it("handles missing photos", () => {
        expect(coverFirst(undefined, 1)).toEqual([]);
    });
});
