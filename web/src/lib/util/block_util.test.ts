import { refreshAll } from "$app/navigation";
import { addMessages, init } from "svelte-i18n";
import { beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { Block } from "#lib/models/block.ts";
import { blocks_delete } from "#lib/stores/block_store.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { APIError } from "#lib/util/api_util.ts";
import { unblockUser } from "./block_util";

vi.mock("$app/navigation", () => ({ refreshAll: vi.fn(async () => {}) }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/block_store.ts", () => ({ blocks_delete: vi.fn(async () => {}) }));

const block = Object.assign(new Block("blocker00000001", "blocked00000001"), { id: "block0000000001" });

beforeAll(() => {
    addMessages("en", { "user-unblocked": "Unblocked {acct}. Follows were not restored." });
    init({ fallbackLocale: "en", initialLocale: "en" });
});

beforeEach(() => vi.clearAllMocks());

describe("unblockUser", () => {
    it("deletes the block, shows the success toast for five seconds and refreshes", async () => {
        const order: string[] = [];
        vi.mocked(blocks_delete).mockImplementationOnce(async () => { order.push("delete"); });
        vi.mocked(show_toast).mockImplementationOnce(() => { order.push("toast"); });
        vi.mocked(refreshAll).mockImplementationOnce(async () => { order.push("refresh"); });

        await unblockUser(block, "bob@remote.example");

        expect(blocks_delete).toHaveBeenCalledWith(block);
        expect(show_toast).toHaveBeenCalledWith({
            type: "success",
            icon: "check",
            text: "Unblocked bob@remote.example. Follows were not restored.",
        }, 5000);
        expect(order).toEqual(["delete", "toast", "refresh"]);
    });

    it("skips the refresh when the caller updates its own view", async () => {
        await unblockUser(block, "bob", { refresh: false });

        expect(show_toast).toHaveBeenCalledOnce();
        expect(refreshAll).not.toHaveBeenCalled();
    });

    it("rethrows a failed delete without a success toast or refresh", async () => {
        const failure = new APIError(500, "boom");
        vi.mocked(blocks_delete).mockRejectedValueOnce(failure);

        await expect(unblockUser(block, "bob")).rejects.toBe(failure);
        expect(show_toast).not.toHaveBeenCalled();
        expect(refreshAll).not.toHaveBeenCalled();
    });
});
