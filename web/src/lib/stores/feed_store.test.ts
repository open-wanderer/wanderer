import { beforeEach, describe, expect, it, vi } from "vitest";
import type { FeedItem } from "#lib/models/feed.ts";

type Store = typeof import("./feed_store.ts");

// The store keeps the loaded feed in the module, so every test starts from a fresh one.
let store: Store;

beforeEach(async () => {
    vi.resetModules();
    store = await import("./feed_store.ts");
});

function row(id: string, author: string): FeedItem {
    return {
        id,
        actor: author,
        item: `item-${id}`,
        type: "trail",
        created: "2026-12-01 10:00:00.000Z",
        expand: { item: { id: `item-${id}`, author } },
    } as unknown as FeedItem;
}

function rows(from: number, count: number, author = "aaaaaaaaaaaaaaa") {
    return Array.from({ length: count }, (_, i) => row(`r${from + i}`, author));
}

function page(items: FeedItem[], extra: Record<string, unknown> = {}) {
    return { items, page: 1, perPage: 10, totalItems: 95, totalPages: 10, ...extra };
}

function fetchReturning(body: unknown, ok = true, status = 200) {
    return vi.fn(async (_input: RequestInfo | URL, _init?: RequestInit) =>
        Response.json(body, { status: ok ? status : 500 }),
    );
}

function query(request: ReturnType<typeof fetchReturning>, call = 0) {
    return new URL(String(request.mock.calls[call][0]), "http://localhost").searchParams;
}

describe("feed_reload", () => {
    it("asks for all pages shown so far in one request and reports the page it covers", async () => {
        const request = fetchReturning(page(rows(0, 30), { perPage: 30, totalPages: 4 }));

        const result = await store.feed_reload(3, request);

        expect(request).toHaveBeenCalledTimes(1);
        expect(Object.fromEntries(query(request))).toEqual({ page: "1", perPage: "30", sort: "-created" });
        expect(result.page).toBe(3);
        expect(result.perPage).toBe(10);
        expect(result.totalPages).toBe(10);
        expect(result.items).toHaveLength(30);
    });

    it("lets the next page append to the reloaded feed without repeating an item", async () => {
        await store.feed_reload(3, fetchReturning(page(rows(0, 30))));

        const request = fetchReturning(page([...rows(29, 1), ...rows(30, 10)], { page: 4 }));
        const next = await store.feed_index(4, 10, request);

        expect(query(request).get("page")).toBe("4");
        expect(next.items.map((item) => item.id)).toEqual(rows(0, 40).map((item) => item.id));
    });

    it("covers at most 50 pages", async () => {
        const request = fetchReturning(page(rows(0, 3), { totalItems: 3, totalPages: 1 }));

        const result = await store.feed_reload(80, request);

        expect(query(request).get("perPage")).toBe("500");
        expect(result.page).toBe(50);
    });

    it("covers at least one page", async () => {
        const request = fetchReturning(page([]));

        await store.feed_reload(0, request);

        expect(query(request).get("perPage")).toBe("10");
    });

    it("rejects and keeps the stored feed when the request fails", async () => {
        await store.feed_index(1, 10, fetchReturning(page(rows(0, 10))));

        await expect(store.feed_reload(1, fetchReturning({ message: "boom" }, false))).rejects.toMatchObject({
            status: 500,
        });

        expect(store.feed_remove_author("nobody")).toHaveLength(10);
    });
});

describe("feed_index", () => {
    it("replaces the feed on page one and appends later pages", async () => {
        await store.feed_index(1, 10, fetchReturning(page(rows(0, 10))));
        const second = await store.feed_index(2, 10, fetchReturning(page(rows(10, 10), { page: 2 })));
        expect(second.items).toHaveLength(20);

        const again = await store.feed_index(1, 10, fetchReturning(page(rows(0, 10))));
        expect(again.items).toHaveLength(10);
    });

    it("skips an item that an earlier page already holds", async () => {
        await store.feed_index(1, 10, fetchReturning(page(rows(0, 10))));

        const result = await store.feed_index(2, 10, fetchReturning(page([...rows(9, 1), ...rows(10, 9)], { page: 2 })));

        expect(result.items.map((item) => item.id)).toEqual(rows(0, 19).map((item) => item.id));
    });

    it("throws the server's error", async () => {
        await expect(store.feed_index(1, 10, fetchReturning({ message: "nope" }, false))).rejects.toMatchObject({
            status: 500,
            message: "nope",
        });
    });
});

describe("feed_remove_author", () => {
    it("drops the author's items and keeps the order of the rest", async () => {
        const items = [row("r0", "b"), row("r1", "c"), row("r2", "b"), row("r3", "d")];
        await store.feed_index(1, 10, fetchReturning(page(items)));

        const left = store.feed_remove_author("b");

        expect(left.map((item) => item.id)).toEqual(["r1", "r3"]);
    });

    it("keeps the removal for the pages that follow", async () => {
        await store.feed_index(1, 10, fetchReturning(page([row("r0", "b"), row("r1", "c")])));
        store.feed_remove_author("b");

        const next = await store.feed_index(2, 10, fetchReturning(page([row("r2", "d")], { page: 2 })));

        expect(next.items.map((item) => item.id)).toEqual(["r1", "r2"]);
    });

    it("keeps rows that carry no item", async () => {
        const orphan = { id: "r9", expand: {} } as unknown as FeedItem;
        await store.feed_index(1, 10, fetchReturning(page([orphan, row("r0", "b")])));

        expect(store.feed_remove_author("b").map((item) => item.id)).toEqual(["r9"]);
    });
});
