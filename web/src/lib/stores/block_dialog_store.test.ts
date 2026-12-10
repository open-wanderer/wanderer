import { afterEach, describe, expect, it, vi } from "vitest";
import type { Block } from "#lib/models/block.ts";
import { APIError } from "#lib/util/api_util.ts";
import { BlockLimitError, blocks_create } from "./block_store";
import { blockDialog, closeBlockDialog, runBlock } from "./block_dialog_store.svelte";

vi.mock("./block_store", async (importOriginal) => ({
    ...(await importOriginal<typeof import("./block_store")>()),
    blocks_create: vi.fn(),
}));

const ACTOR = "aaaaaaaaaaaaaaa";
const row = { id: "bbbbbbbbbbbbbbb", blocker: "ccccccccccccccc", blocked: ACTOR } as Block;

function deferred<T>() {
    let resolve!: (value: T) => void;
    let reject!: (reason?: unknown) => void;
    const promise = new Promise<T>((res, rej) => {
        resolve = res;
        reject = rej;
    });
    return { promise, resolve, reject };
}

afterEach(() => {
    vi.resetAllMocks();
    closeBlockDialog();
});

describe("runBlock", () => {
    it("sends one PUT and returns the row", async () => {
        vi.mocked(blocks_create).mockResolvedValueOnce(row);

        await expect(runBlock(ACTOR)).resolves.toEqual({ outcome: "blocked", block: row });

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(ACTOR);
    });

    it("holds the actor while the request runs and frees it afterwards", async () => {
        const pending = deferred<Block>();
        vi.mocked(blocks_create).mockReturnValueOnce(pending.promise);

        const result = runBlock(ACTOR);
        expect(blockDialog.pendingActorId).toBe(ACTOR);

        pending.resolve(row);
        await result;
        expect(blockDialog.pendingActorId).toBeNull();
    });

    it("answers busy and sends nothing while a request runs", async () => {
        const pending = deferred<Block>();
        vi.mocked(blocks_create).mockReturnValueOnce(pending.promise);

        const first = runBlock(ACTOR);
        await expect(runBlock(ACTOR)).resolves.toEqual({ outcome: "busy" });
        await expect(runBlock("zzzzzzzzzzzzzzz")).resolves.toEqual({ outcome: "busy" });
        expect(blocks_create).toHaveBeenCalledTimes(1);
        expect(blockDialog.pendingActorId).toBe(ACTOR);

        pending.resolve(row);
        await first;
    });

    it("maps the cap to limit and frees the actor", async () => {
        vi.mocked(blocks_create).mockRejectedValueOnce(new BlockLimitError());

        await expect(runBlock(ACTOR)).resolves.toEqual({ outcome: "limit" });
        expect(blockDialog.pendingActorId).toBeNull();
    });

    it.each([
        ["an API error", new APIError(500, "boom")],
        ["a network error", new TypeError("fetch failed")],
    ])("maps %s to failed, frees the actor and allows the next request", async (_name, error) => {
        vi.mocked(blocks_create).mockRejectedValueOnce(error).mockResolvedValueOnce(row);

        await expect(runBlock(ACTOR)).resolves.toEqual({ outcome: "failed" });
        expect(blockDialog.pendingActorId).toBeNull();

        await expect(runBlock(ACTOR)).resolves.toEqual({ outcome: "blocked", block: row });
    });
});
