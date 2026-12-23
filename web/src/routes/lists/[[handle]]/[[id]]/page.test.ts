import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
    lists_show: vi.fn(),
    lists_search_filter: vi.fn(),
    blocks_for: vi.fn(),
}));
vi.mock("$app/env", () => ({ browser: false }));
vi.mock("#lib/stores/list_store.ts", () => ({
    lists_show: mocks.lists_show,
    lists_search_filter: mocks.lists_search_filter,
}));
vi.mock("#lib/stores/block_store.ts", () => ({ blocks_for: mocks.blocks_for }));

import { load } from "./+page.ts";

const viewer_block = { id: "block000000001", created: "2026-12-01 10:00:00.000Z" };

const event = (params: Record<string, string>) =>
    ({ params, fetch: vi.fn(), parent: vi.fn() }) as never;

beforeEach(() => {
    for (const mock of Object.values(mocks)) mock.mockReset();
});

describe("list load", () => {
    it("returns the block the list carries and does not read the viewer's blocks", async () => {
        const list = { id: "list00000000001", author: "author000000001", viewer_block };
        mocks.lists_show.mockResolvedValue(list);
        const e = event({ handle: "@bob@wanderer.test", id: list.id });

        const data = (await load(e)) as { block: unknown; lists: { items: unknown[] } };

        expect(data.block).toEqual(viewer_block);
        expect(data.lists.items).toEqual([list]);
        expect(mocks.blocks_for).not.toHaveBeenCalled();
        expect((e as { parent: ReturnType<typeof vi.fn> }).parent).not.toHaveBeenCalled();
    });

    it("returns no block for a list without one", async () => {
        mocks.lists_show.mockResolvedValue({ id: "list00000000001", author: "author000000001" });

        const data = (await load(event({ handle: "@bob@wanderer.test", id: "list00000000001" }))) as { block: unknown };

        expect(data.block).toBeNull();
    });
});
