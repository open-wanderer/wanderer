import { isHttpError, isRedirect } from "@sveltejs/kit";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { Block } from "#lib/models/block.ts";
import type { Trail } from "#lib/models/trail.ts";

const mocks = vi.hoisted(() => ({ trails_show: vi.fn(), blocks_for: vi.fn() }));
vi.mock("#lib/stores/trail_store.ts", () => ({ trails_show: mocks.trails_show }));
vi.mock("#lib/stores/block_store.ts", () => ({ blocks_for: mocks.blocks_for }));

import { APIError } from "#lib/util/api_util.ts";
import { load as mapLoad } from "../../routes/map/trail/[handle]/[id]/+page.ts";
import { load as printLoad } from "../../routes/map/trail/[handle]/[id]/print/+page.ts";
import { load as viewLoad } from "../../routes/trail/view/[handle]/[id]/+page.ts";
import { loadTrailWithBlock } from "./trail_block_load.ts";

const AUTHOR = "aaaaaaaaaaaaaaa";
const VIEWER = "vvvvvvvvvvvvvvv";
const trail = { id: "ttttttttttttttt", name: "t", author: AUTHOR } as Trail;
const block = { id: "bbbbbbbbbbbbbbb", blocker: VIEWER, blocked: AUTHOR } as Block;

function event(user: { actor?: string } | null, url = "http://localhost/map/trail/@a@b/ttttttttttttttt") {
    return {
        params: { handle: "@a@b", id: trail.id },
        url: new URL(url),
        fetch: vi.fn(),
        parent: vi.fn(async () => ({ user })),
    } as never;
}

beforeEach(() => {
    mocks.trails_show.mockReset().mockResolvedValue(trail);
    mocks.blocks_for.mockReset().mockResolvedValue(null);
});

describe("loadTrailWithBlock", () => {
    it("looks up the viewer's block on the author of a trail by someone else", async () => {
        mocks.blocks_for.mockResolvedValue(block);
        const e = event({ actor: VIEWER });

        expect(await loadTrailWithBlock(e)).toEqual({ trail, block });
        expect(mocks.blocks_for).toHaveBeenCalledExactlyOnceWith(AUTHOR, expect.any(Function));
    });

    it("looks up nothing for the author themselves or an anonymous viewer", async () => {
        expect(await loadTrailWithBlock(event({ actor: AUTHOR }))).toEqual({ trail, block: null });
        expect(await loadTrailWithBlock(event(null))).toEqual({ trail, block: null });
        expect(mocks.blocks_for).not.toHaveBeenCalled();
    });

    it("keeps the share token", async () => {
        await loadTrailWithBlock(event({ actor: VIEWER }, "http://localhost/map/trail/@a@b/ttttttttttttttt?share=token"));

        expect(mocks.trails_show).toHaveBeenCalledExactlyOnceWith(trail.id, "@a@b", "token", "track", expect.any(Function));
    });

    it("turns an API failure into an error page of the same status", async () => {
        mocks.trails_show.mockRejectedValue(new APIError(404, "not found"));

        const failure = await loadTrailWithBlock(event({ actor: VIEWER })).catch((e) => e);

        expect(isHttpError(failure, 404)).toBe(true);
    });

    it("answers not found for the coded 403 of a suspended author", async () => {
        const refusal = { status: 403, message: "This content is not available.", data: { content: { code: "suspended" } } };
        mocks.trails_show.mockRejectedValue(new APIError(403, refusal.message, refusal));

        const failure = await loadTrailWithBlock(event({ actor: VIEWER })).catch((e) => e);

        expect(isHttpError(failure, 404)).toBe(true);
        expect(failure.body.message).toBe("Not found");
    });

    it("keeps the status of any other 403", async () => {
        mocks.trails_show.mockRejectedValue(new APIError(403, "Forbidden"));

        const failure = await loadTrailWithBlock(event({ actor: VIEWER })).catch((e) => e);

        expect(isHttpError(failure, 403)).toBe(true);
    });
});

describe("the trail routes", () => {
    it.each([
        ["canonical map route", mapLoad],
        ["trail view route", viewLoad],
    ] as const)("%s returns the block with the trail", async (_, load) => {
        mocks.blocks_for.mockResolvedValue(block);

        expect(await load(event({ actor: VIEWER }))).toEqual({ trail, block });
    });

    it("print route returns only the trail when the author is not blocked", async () => {
        expect(await printLoad(event({ actor: VIEWER }))).toEqual({ trail });
    });

    it("print route sends a viewer who blocks the author to the trail page and keeps the query", async () => {
        mocks.blocks_for.mockResolvedValue(block);

        const failure = await Promise.resolve(
            printLoad(event({ actor: VIEWER }, "http://localhost/map/trail/@a@b/ttttttttttttttt/print?share=token")),
        ).catch((e) => e);

        expect(isRedirect(failure)).toBe(true);
        expect(failure.status).toBe(307);
        expect(failure.location).toBe("/map/trail/@a@b/ttttttttttttttt?share=token");
    });
});
