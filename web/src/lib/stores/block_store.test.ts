import { afterEach, describe, expect, it, vi } from "vitest";
import { APIError } from "#lib/util/api_util.ts";
import { Block } from "#lib/models/block.ts";
import { BlockLimitError, blocks_create, blocks_delete, blocks_for, blocks_index } from "./block_store";

const TARGET = "aaaaaaaaaaaaaaa";
const created = "2026-12-01 10:00:00.000Z";

function fetchReturning(response: Response | (() => Response)) {
    return vi.fn(async (_input: RequestInfo | URL, _init?: RequestInit) =>
        typeof response === "function" ? response() : response,
    );
}

function params(request: ReturnType<typeof fetchReturning>) {
    return new URL(String(request.mock.calls[0][0]), "http://localhost").searchParams;
}

afterEach(() => vi.unstubAllGlobals());

describe("blocks_index", () => {
    it("requests the newest page with the blocked actor expanded", async () => {
        const page = { items: [], page: 1, perPage: 20, totalItems: 0, totalPages: 0 };
        const request = fetchReturning(Response.json(page));

        const result = await blocks_index(20, request);

        expect(result).toEqual(page);
        const url = new URL(String(request.mock.calls[0][0]), "http://localhost");
        expect(url.pathname).toBe("/api/v1/block");
        expect(Object.fromEntries(url.searchParams)).toEqual({
            page: "1",
            perPage: "20",
            sort: "-created,-id",
            expand: "blocked",
        });
        expect(request.mock.calls[0][1]?.method).toBe("GET");
    });

    it("pages by keyset so removed rows do not shift the next page", async () => {
        const request = fetchReturning(Response.json({ items: [] }));

        await blocks_index(20, request, { created, id: TARGET });

        expect(params(request).get("filter")).toBe(
            `(created < "${created}" || (created = "${created}" && id < "${TARGET}"))`,
        );
        expect(params(request).get("page")).toBe("1");
    });

    it.each([
        { created: `${created}" || id != "`, id: TARGET },
        { created, id: `${TARGET}" || id != "` },
        { created, id: "short" },
        { created: "yesterday", id: TARGET },
        { created: undefined, id: TARGET },
        { created, id: undefined },
    ])("rejects an invalid cursor %j before any request", async (after) => {
        const request = fetchReturning(Response.json({ items: [] }));

        await expect(blocks_index(20, request, after)).rejects.toThrow();
        expect(request).not.toHaveBeenCalled();
    });

    it("throws an APIError for a failed response", async () => {
        const request = fetchReturning(Response.json({ message: "nope", detail: { a: 1 } }, { status: 500 }));

        await expect(blocks_index(20, request)).rejects.toMatchObject({ status: 500, message: "nope", detail: { a: 1 } });
    });
});

describe("blocks_for", () => {
    it("returns the block on the actor", async () => {
        const block = { id: "block0000000001", blocker: "me", blocked: TARGET };
        const request = fetchReturning(Response.json({ items: [block] }));

        expect(await blocks_for(TARGET, request)).toEqual(block);
        expect(params(request).get("perPage")).toBe("1");
        expect(params(request).get("filter")).toBe(`blocked = "${TARGET}"`);
    });

    it("returns null when the actor is not blocked", async () => {
        expect(await blocks_for(TARGET, fetchReturning(Response.json({ items: [] })))).toBeNull();
    });

    it("returns null without a request for an id that cannot be an actor id", async () => {
        const request = fetchReturning(Response.json({ items: [{ id: "x" }] }));

        expect(await blocks_for(`${TARGET}" || id != "`, request)).toBeNull();
        expect(await blocks_for("short", request)).toBeNull();
        expect(request).not.toHaveBeenCalled();
    });

    it("throws an APIError for a failed response", async () => {
        const request = fetchReturning(Response.json({ message: "nope" }, { status: 403 }));

        await expect(blocks_for(TARGET, request)).rejects.toBeInstanceOf(APIError);
    });
});

describe("blocks_create", () => {
    it("puts the target as JSON and returns the block", async () => {
        const block = { id: "block0000000001", blocker: "me", blocked: TARGET };
        const request = fetchReturning(Response.json(block));

        expect(await blocks_create(TARGET, request)).toEqual(block);
        expect(request.mock.calls[0]).toEqual(["/api/v1/block", {
            method: "PUT",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ blocked: TARGET }),
        }]);
    });

    it("reports the cap as a BlockLimitError", async () => {
        const request = fetchReturning(Response.json({
            message: "Failed to create record.",
            data: { blocked: { code: "block_limit", message: "Block limit reached." } },
        }, { status: 400 }));

        const failure = await blocks_create(TARGET, request).catch((e) => e);

        expect(failure).toBeInstanceOf(BlockLimitError);
        expect(failure).not.toBeInstanceOf(APIError);
    });

    it.each([
        ["another coded refusal", 400, { message: "x", data: { blocked: { code: "block_self" } } }],
        ["a refusal on another field", 400, { message: "x", data: { blockee: { code: "block_limit" } } }],
        ["the cap code with a server error", 500, { message: "x", data: { blocked: { code: "block_limit" } } }],
        ["a plain 400", 400, { message: "invalid_params" }],
        ["a server error", 500, { message: "boom" }],
    ])("throws an APIError for %s", async (_name, status, body) => {
        const request = fetchReturning(Response.json(body, { status }));

        const failure = await blocks_create(TARGET, request).catch((e) => e);

        expect(failure).toBeInstanceOf(APIError);
        expect(failure).not.toBeInstanceOf(BlockLimitError);
        expect(failure.status).toBe(status);
    });

    it("throws an APIError when the error body is not JSON", async () => {
        const request = fetchReturning(new Response("Bad gateway", { status: 502 }));

        const failure = await blocks_create(TARGET, request).catch((e) => e);

        expect(failure).toBeInstanceOf(APIError);
        expect(failure.status).toBe(502);
    });

    it("lets a network error through unchanged", async () => {
        const failure = new TypeError("Failed to fetch");
        const request = vi.fn(async () => { throw failure; });

        await expect(blocks_create(TARGET, request)).rejects.toBe(failure);
    });
});

describe("blocks_delete", () => {
    it("sends DELETE for the block", async () => {
        const request = fetchReturning(Response.json({ acknowledged: true }));
        const block = new Block("me", TARGET);
        block.id = "block0000000001";

        await blocks_delete(block, request);

        expect(request.mock.calls[0]).toEqual(["/api/v1/block/block0000000001", { method: "DELETE" }]);
    });

    it("throws an APIError on failure", async () => {
        const request = fetchReturning(Response.json({ message: "Not found." }, { status: 404 }));
        const block = new Block("me", TARGET);
        block.id = "block0000000001";

        await expect(blocks_delete(block, request)).rejects.toMatchObject({ status: 404, message: "Not found." });
    });

    it("uses the global fetch by default", async () => {
        const request = fetchReturning(Response.json({ acknowledged: true }));
        vi.stubGlobal("fetch", request);
        const block = new Block("me", TARGET);
        block.id = "block0000000001";

        await blocks_delete(block);

        expect(request).toHaveBeenCalledOnce();
    });
});
