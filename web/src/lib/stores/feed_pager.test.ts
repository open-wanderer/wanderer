import { describe, expect, it, vi } from "vitest";
import type { FeedItem } from "#lib/models/feed.ts";
import type { Trail } from "#lib/models/trail.ts";
import { AUTO_PAGES, FeedPager } from "./feed_pager.svelte";

function entry(id: string, type: FeedItem["type"] = "trail", item: Record<string, unknown> = {}): FeedItem {
    return { id, type, item: id, created: "2026-12-01", expand: { item: { id, ...item } } } as unknown as FeedItem;
}

describe("FeedPager", () => {
    it("starts from the first page and appends later pages without repeats", async () => {
        const fetchNext = vi.fn().mockResolvedValue({ items: [entry("b"), entry("c")], done: true });
        const pager = new FeedPager(fetchNext, { items: [entry("a"), entry("b")], done: false });
        expect(pager.loaded).toBe(true);

        await pager.loadMore();
        expect(pager.items.map((e) => e.id)).toEqual(["a", "b", "c"]);
        expect(pager.done).toBe(true);

        await pager.loadMore();
        expect(fetchNext).toHaveBeenCalledTimes(1);
    });

    it("remembers a failed page so that it can be retried", async () => {
        const fetchNext = vi
            .fn()
            .mockRejectedValueOnce(new Error("offline"))
            .mockResolvedValueOnce({ items: [entry("a")], done: true });
        const pager = new FeedPager(fetchNext);
        vi.spyOn(console, "error").mockImplementation(() => {});

        await pager.loadMore();
        expect(pager.failed).toBe(true);
        expect(pager.loaded).toBe(true);

        await pager.loadMore();
        expect(pager.failed).toBe(false);
        expect(pager.items.map((e) => e.id)).toEqual(["a"]);
    });

    it("pauses scrolling after a few pages until the button is used", async () => {
        const fetchNext = vi.fn().mockResolvedValue({ items: [], done: false });
        const pager = new FeedPager(fetchNext, { items: [entry("a")], done: false });

        for (let i = 0; i < AUTO_PAGES + 1; i++) {
            await pager.loadMore();
        }
        expect(fetchNext).toHaveBeenCalledTimes(AUTO_PAGES);
        expect(pager.paused).toBe(true);

        await pager.loadMore(true);
        expect(fetchNext).toHaveBeenCalledTimes(AUTO_PAGES + 1);
        expect(pager.paused).toBe(false);
        expect(pager.byButton).toBe(false);

        await pager.loadMore();
        expect(fetchNext).toHaveBeenCalledTimes(AUTO_PAGES + 2);
    });

    it("drops a deleted trail together with its summit logs", () => {
        const pager = new FeedPager(vi.fn(), {
            items: [entry("t1"), entry("s1", "summit_log", { trail: "t1" }), entry("s2", "summit_log", { trail: "t2" })],
            done: true,
        });
        pager.removeTrail("t1");
        expect(pager.items.map((e) => e.id)).toEqual(["s2"]);
    });

    it("shows a changed trail, and drops it from a public feed once it is private", () => {
        const changed = { id: "t1", name: "renamed", public: false } as Trail;

        const own = new FeedPager(vi.fn(), { items: [entry("t1")], done: true });
        own.updateTrail(changed);
        expect((own.items[0].expand.item as Trail).name).toBe("renamed");

        const pub = new FeedPager(vi.fn(), { items: [entry("t1")], done: true });
        pub.updateTrail(changed, true);
        expect(pub.items).toEqual([]);
    });
});
