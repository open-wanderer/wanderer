import { describe, expect, it, vi } from "vitest";
import { loadFollowsPages, MAX_FOLLOW_PAGE_REQUESTS, type FollowsPage } from "./follows_paging.ts";

type Page = FollowsPage<string>;

function page(pageNumber: number, items: string[], next: string | null): Page {
    return { page: pageNumber, items, next };
}

const hasMore = (current: Page) => !!current.next;

describe("loadFollowsPages", () => {
    it("appends the next page and stops when it has items", async () => {
        const fetchNext = vi.fn(async (current: Page) => page(current.page + 1, ["c", "d"], "cursor-3"));

        const result = await loadFollowsPages(page(1, ["a", "b"], "cursor-2"), fetchNext, hasMore, () => true);

        expect(fetchNext).toHaveBeenCalledTimes(1);
        expect(result).toEqual(page(2, ["a", "b", "c", "d"], "cursor-3"));
    });

    it("asks for the page after an empty one while the collection goes on", async () => {
        const responses = [page(2, [], "cursor-3"), page(3, [], "cursor-4"), page(4, ["x"], null)];
        const cursors: (string | null | undefined)[] = [];
        const fetchNext = vi.fn(async (current: Page) => {
            cursors.push(current.next);
            return responses.shift()!;
        });

        const result = await loadFollowsPages(page(1, [], "cursor-2"), fetchNext, hasMore, () => true);

        expect(cursors).toEqual(["cursor-2", "cursor-3", "cursor-4"]);
        expect(result).toEqual(page(4, ["x"], null));
    });

    it("stops at an empty last page", async () => {
        const fetchNext = vi.fn(async () => page(2, [], null));

        const result = await loadFollowsPages(page(1, [], "cursor-2"), fetchNext, hasMore, () => true);

        expect(fetchNext).toHaveBeenCalledTimes(1);
        expect(result).toEqual(page(2, [], null));
    });

    it("gives up after a bounded number of empty pages", async () => {
        const fetchNext = vi.fn(async (current: Page) => page(current.page + 1, [], "more"));

        const result = await loadFollowsPages(page(1, [], "more"), fetchNext, hasMore, () => true);

        expect(fetchNext).toHaveBeenCalledTimes(MAX_FOLLOW_PAGE_REQUESTS);
        expect(result?.items).toEqual([]);
    });

    it("drops the result once the page shows another list", async () => {
        let current = true;
        const fetchNext = vi.fn(async (list: Page) => {
            current = false;
            return page(list.page + 1, [], "more");
        });

        const result = await loadFollowsPages(page(1, [], "more"), fetchNext, hasMore, () => current);

        expect(result).toBeUndefined();
        expect(fetchNext).toHaveBeenCalledTimes(1);
    });
});
