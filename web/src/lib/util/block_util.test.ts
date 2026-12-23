import { refreshAll } from "$app/navigation";
import { addMessages, init } from "svelte-i18n";
import { beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { Block } from "#lib/models/block.ts";
import { blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { APIError } from "#lib/util/api_util.ts";
import { announceBlocked, finishBlock, showBlockError, unblockAuthor, unblockUser, unblockViewerBlock } from "./block_util";

vi.mock("$app/navigation", () => ({ refreshAll: vi.fn(async () => {}) }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/block_store.ts", () => ({
    blocks_delete: vi.fn(async () => {}),
    blocks_for: vi.fn(async () => null),
}));

const block = Object.assign(new Block("blocker00000001", "blocked00000001"), { id: "block0000000001" });

beforeAll(() => {
    addMessages("en", {
        "user-unblocked": "Unblocked {acct}.",
        "user-blocked": "Blocked {acct}.",
        "error-blocking-user": "Could not block.",
        "error-blocking-user-limit": "At most {limit, number} users.",
        "error-unblocking-user": "Could not unblock.",
    });
    init({ fallbackLocale: "en", initialLocale: "en" });
});

beforeEach(() => vi.clearAllMocks());

describe("unblockUser", () => {
    it("deletes the block, shows the success toast and refreshes", async () => {
        const order: string[] = [];
        vi.mocked(blocks_delete).mockImplementationOnce(async () => { order.push("delete"); });
        vi.mocked(show_toast).mockImplementationOnce(() => { order.push("toast"); });
        vi.mocked(refreshAll).mockImplementationOnce(async () => { order.push("refresh"); });

        await unblockUser(block, "bob@remote.example");

        expect(blocks_delete).toHaveBeenCalledWith(block);
        expect(show_toast).toHaveBeenCalledWith({
            type: "success",
            icon: "check",
            text: "Unblocked bob@remote.example.",
        });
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

describe("announceBlocked", () => {
    it("shows one success toast with the handle for five seconds", () => {
        announceBlocked("bob@remote.example");

        expect(show_toast).toHaveBeenCalledExactlyOnceWith(
            { type: "success", icon: "check", text: "Blocked bob@remote.example." },
            5000,
        );
    });
});

describe("showBlockError", () => {
    it("shows the plain error toast for a failure", () => {
        showBlockError("failed");

        expect(show_toast).toHaveBeenCalledExactlyOnceWith({ type: "error", icon: "close", text: "Could not block." });
    });

    it("shows the cap message with the localized limit for six seconds", () => {
        showBlockError("limit");

        expect(show_toast).toHaveBeenCalledExactlyOnceWith(
            { type: "error", icon: "close", text: "At most 2,000 users." },
            6000,
        );
    });
});

describe("finishBlock", () => {
    it("runs the step of the surface with the row and shows no toast", async () => {
        const step = vi.fn();

        await finishBlock(block, "bob", step);

        expect(step).toHaveBeenCalledExactlyOnceWith(block);
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("waits for an asynchronous step", async () => {
        const order: string[] = [];
        const step = vi.fn(async () => {
            await Promise.resolve();
            order.push("step");
        });

        await finishBlock(block, "bob", step);
        order.push("after");

        expect(order).toEqual(["step", "after"]);
    });

    it("shows the toast alone when the surface passes no step", async () => {
        await finishBlock(block, "bob");

        expect(show_toast).toHaveBeenCalledOnce();
    });

    it("swallows a failing step, since the block exists", async () => {
        const error = vi.spyOn(console, "error").mockImplementation(() => {});

        await expect(finishBlock(block, "bob", async () => Promise.reject(new Error("x")))).resolves.toBeUndefined();

        expect(show_toast).not.toHaveBeenCalled();
        error.mockRestore();
    });
});

describe("unblockAuthor", () => {
    it("deletes the block it finds and refreshes", async () => {
        vi.mocked(blocks_for).mockResolvedValueOnce(block);

        await expect(unblockAuthor("blocked00000001", "bob")).resolves.toBe(true);

        expect(blocks_for).toHaveBeenCalledWith("blocked00000001");
        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(block);
        expect(refreshAll).toHaveBeenCalledTimes(1);
    });

    it("returns true without a request when no block exists any more", async () => {
        vi.mocked(blocks_for).mockResolvedValueOnce(null);

        await expect(unblockAuthor("blocked00000001", "bob")).resolves.toBe(true);

        expect(blocks_delete).not.toHaveBeenCalled();
        expect(show_toast).not.toHaveBeenCalled();
    });

    it.each([
        ["the lookup", () => vi.mocked(blocks_for).mockRejectedValueOnce(new APIError(500, "boom"))],
        ["the delete", () => {
            vi.mocked(blocks_for).mockResolvedValueOnce(block);
            vi.mocked(blocks_delete).mockRejectedValueOnce(new APIError(500, "boom"));
        }],
    ])("shows the unblock error toast and returns false when %s fails", async (_name, arrange) => {
        arrange();

        await expect(unblockAuthor("blocked00000001", "bob")).resolves.toBe(false);

        expect(show_toast).toHaveBeenCalledExactlyOnceWith({ type: "error", icon: "close", text: "Could not unblock." });
        expect(refreshAll).not.toHaveBeenCalled();
    });
});

describe("unblockViewerBlock", () => {
    const viewerBlock = { id: "block0000000001", created: "2026-12-01 10:00:00.000Z" };

    it("deletes the block it is given without looking anything up", async () => {
        await expect(unblockViewerBlock(viewerBlock, "bob")).resolves.toBe(true);

        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(viewerBlock);
        expect(blocks_for).not.toHaveBeenCalled();
        expect(refreshAll).toHaveBeenCalledTimes(1);
    });

    it.each([null, undefined])("returns false without a request for %s", async (missing) => {
        await expect(unblockViewerBlock(missing, "bob")).resolves.toBe(false);

        expect(blocks_delete).not.toHaveBeenCalled();
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("shows the unblock error toast and returns false when the delete fails", async () => {
        vi.mocked(blocks_delete).mockRejectedValueOnce(new APIError(500, "boom"));

        await expect(unblockViewerBlock(viewerBlock, "bob")).resolves.toBe(false);

        expect(show_toast).toHaveBeenCalledExactlyOnceWith({ type: "error", icon: "close", text: "Could not unblock." });
        expect(refreshAll).not.toHaveBeenCalled();
    });
});
