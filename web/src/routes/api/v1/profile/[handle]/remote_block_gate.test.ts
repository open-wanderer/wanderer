import type { RequestEvent } from "@sveltejs/kit";
import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
    getActorResponseForHandle: vi.fn(),
    fetchExternalJson: vi.fn(),
}));

vi.mock("#lib/util/activitypub_server_util.ts", () => ({
    getActorResponseForHandle: mocks.getActorResponseForHandle,
}));
vi.mock("#lib/util/secure_fetch_util.ts", async (original) => ({
    ...(await original<typeof import("#lib/util/secure_fetch_util.ts")>()),
    fetchExternalJson: mocks.fetchExternalJson,
}));
vi.mock("#lib/server/category_preference_filter.ts", () => ({
    withTrailPreferenceMeiliFilter: vi.fn(async (_event: unknown, filter: unknown) => filter),
}));

import { GET as boundingBox } from "../../trail/bounding-box/+server";
import { GET as feed } from "./feed/+server";
import { POST as lists } from "./lists/+server";
import { POST as trails } from "./trails/+server";
import { GET as stats } from "./stats/+server";

const viewerBlock = { id: "block000000001", created: "2026-12-01 10:00:00.000Z" };
const actor = {
    id: "actor0000000002",
    is_local: false,
    iri: "https://remote.example/ap/users/bob",
    preferred_username: "bob",
    domain: "remote.example",
};
const blockedActor = { ...actor, viewer_block: viewerBlock };
const reveal = "?show_blocked=actor0000000002";
// What a modified instance could send along with its own records.
const theirs = { id: "../trail/abc", created: "2026-12-02 10:00:00.000Z" };

function event(path: string, query = "", body?: unknown) {
    const url = `http://localhost/api/v1/profile/bob/${path}${query}`;
    return {
        params: { handle: "bob@remote.example" },
        url: new URL(url),
        request: new Request(url, { method: body === undefined ? "GET" : "POST", body: body === undefined ? undefined : JSON.stringify(body) }),
        fetch: vi.fn(),
        locals: {},
    } as unknown as RequestEvent;
}

function boundingBoxEvent(query = "") {
    return {
        url: new URL(`http://localhost/api/v1/trail/bounding-box?handle=bob${query ? `&${query}` : ""}`),
        locals: { pb: { authStore: { record: { id: "me" } } }, ms: { multiSearch: vi.fn() } },
        fetch: vi.fn(),
    } as unknown as RequestEvent;
}

beforeEach(() => {
    vi.clearAllMocks();
    mocks.getActorResponseForHandle.mockResolvedValue({ actor });
});

describe("remote profile lists", () => {
    const options = { hitsPerPage: 12, page: 1 };
    const remote = () =>
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: { hits: [{ id: "l1" }, { id: "l2" }], totalHits: 2, totalPages: 1 },
        });

    it("answers nothing and sends no request when the viewer blocked the profile", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });

        const response = await lists(event("lists", "", { q: "", options }));

        expect(await response.json()).toMatchObject({ hits: [], totalHits: 0, totalPages: 0, page: 1, hitsPerPage: 12 });
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });

    it("forwards without show_blocked and marks every hit when revealed", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });
        remote();

        const response = await lists(event("lists", `${reveal}&a=b`, { q: "", options }));

        expect(mocks.fetchExternalJson.mock.calls[0][0]).toBe("https://remote.example/api/v1/profile/bob/lists?a=b");
        const body = await response.json();
        expect(body.hits.map((hit: { viewer_block: unknown }) => hit.viewer_block)).toEqual([viewerBlock, viewerBlock]);
        expect(body.totalHits).toBe(2);
    });

    it("forwards unchanged for a profile the viewer did not block", async () => {
        remote();

        const response = await lists(event("lists", "", { q: "", options }));

        const body = await response.json();
        expect(body.hits).toHaveLength(2);
        expect(body.hits.some((hit: object) => "viewer_block" in hit)).toBe(false);
    });

    it("drops the viewer_block the other instance sends", async () => {
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: { hits: [{ id: "l1", viewer_block: theirs }], totalHits: 1, totalPages: 1 },
        });

        const body = await (await lists(event("lists", "", { q: "", options }))).json();

        expect(body.hits).toEqual([{ id: "l1" }]);
    });

    it("replaces the viewer_block the other instance sends when revealed", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: { hits: [{ id: "l1", viewer_block: theirs }], totalHits: 1, totalPages: 1 },
        });

        const body = await (await lists(event("lists", reveal, { q: "", options }))).json();

        expect(body.hits[0].viewer_block).toEqual(viewerBlock);
    });

    it("never forwards when the actor lookup fails", async () => {
        mocks.getActorResponseForHandle.mockRejectedValue(new Error("lookup failed"));
        vi.spyOn(console, "error").mockImplementation(() => {});

        const response = await lists(event("lists", reveal, { q: "", options }));

        expect(response.status).toBeGreaterThanOrEqual(400);
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });
});

describe("remote profile feed", () => {
    const remote = () =>
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: {
                page: 1,
                perPage: 10,
                totalItems: 2,
                totalPages: 1,
                items: [
                    { id: "f1", type: "trail", item: "t1", expand: { item: { id: "t1", photos: ["a.jpg"] } } },
                    { id: "f2", type: "list", item: "l1", expand: { item: { id: "l1" } } },
                ],
            },
        });

    it("answers an empty page and sends no request when the viewer blocked the profile", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });

        const response = await feed(event("feed", "?page=2&perPage=10"));

        expect(await response.json()).toEqual({ page: 2, perPage: 10, totalItems: 0, totalPages: 0, items: [] });
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });

    it("forwards without show_blocked and marks every item when revealed", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });
        remote();

        const response = await feed(event("feed", `${reveal}&page=1`));

        expect(mocks.fetchExternalJson.mock.calls[0][0]).toBe("https://remote.example/api/v1/profile/bob/feed?page=1");
        const body = await response.json();
        expect(body.items.map((item: { expand: { item: { viewer_block: unknown } } }) => item.expand.item.viewer_block)).toEqual([
            viewerBlock,
            viewerBlock,
        ]);
        expect(body.totalItems).toBe(2);
    });

    it("forwards unchanged for a profile the viewer did not block", async () => {
        remote();

        const body = await (await feed(event("feed", "?page=1"))).json();

        expect(body.items).toHaveLength(2);
        expect(body.items.some((item: { expand: { item: object } }) => "viewer_block" in item.expand.item)).toBe(false);
    });

    it("drops the viewer_block the other instance sends, also on nested records", async () => {
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: {
                items: [
                    {
                        id: "f1",
                        type: "list",
                        item: "l1",
                        viewer_block: theirs,
                        expand: { item: { id: "l1", viewer_block: theirs, expand: { trails: [{ id: "t1", viewer_block: theirs }] } } },
                    },
                ],
            },
        });

        const response = await feed(event("feed", "?page=1"));

        expect(await response.text()).not.toContain("viewer_block");
    });

    it("never forwards when the actor lookup fails", async () => {
        mocks.getActorResponseForHandle.mockRejectedValue(new Error("lookup failed"));
        vi.spyOn(console, "error").mockImplementation(() => {});

        const response = await feed(event("feed", reveal));

        expect(response.status).toBeGreaterThanOrEqual(400);
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });
});

describe("remote profile trails", () => {
    const remote = () =>
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: { hits: [{ id: "t1", thumbnail: "a.jpg", iri: "", viewer_block: theirs }], totalHits: 1 },
        });

    it("drops the viewer_block the other instance sends", async () => {
        remote();

        const body = await (await trails(event("trails", "", { q: "" }))).json();

        expect(body.hits).toHaveLength(1);
        expect(body.hits[0]).not.toHaveProperty("viewer_block");
    });

    it("replaces the viewer_block the other instance sends when revealed", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });
        remote();

        const body = await (await trails(event("trails", reveal, { q: "" }))).json();

        expect(body.hits[0].viewer_block).toEqual(viewerBlock);
    });
});

describe("remote profile stats", () => {
    const rows = [{ id: "s1", source: "completed_trail", photos: [] }];
    const remote = () => mocks.fetchExternalJson.mockResolvedValue({ ok: true, status: 200, json: rows });

    it("answers no activities and sends no request when the viewer blocked the profile", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });

        const response = await stats(event("stats"));

        expect(response.status).toBe(200);
        expect(await response.json()).toEqual([]);
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });

    it("forwards without show_blocked and leaves the rows unmarked when revealed", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });
        remote();

        const response = await stats(event("stats", `${reveal}&a=b`));

        expect(mocks.fetchExternalJson.mock.calls[0][0]).toBe("https://remote.example/api/v1/profile/bob/stats?a=b");
        const body = await response.json();
        expect(body).toHaveLength(1);
        expect(body[0]).not.toHaveProperty("viewer_block");
    });

    it("forwards unchanged for a profile the viewer did not block", async () => {
        remote();

        expect(await (await stats(event("stats"))).json()).toHaveLength(1);
        expect(mocks.fetchExternalJson).toHaveBeenCalledTimes(1);
    });

    it("drops the viewer_block the other instance sends", async () => {
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: [{ id: "s1", source: "completed_trail", photos: [], viewer_block: theirs }],
        });

        const body = await (await stats(event("stats"))).json();

        expect(body).toHaveLength(1);
        expect(body[0]).not.toHaveProperty("viewer_block");
    });

    it("never forwards when the actor lookup fails", async () => {
        mocks.getActorResponseForHandle.mockRejectedValue(new Error("lookup failed"));
        vi.spyOn(console, "error").mockImplementation(() => {});

        const response = await stats(event("stats", reveal));

        expect(response.status).toBeGreaterThanOrEqual(400);
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });
});

describe("remote profile map bounds", () => {
    const world = { min_lat: 0, max_lat: 0, min_lon: 0, max_lon: 0, has_trails: false };
    const remote = () =>
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: { min_lat: 1, max_lat: 2, min_lon: 3, max_lon: 4, has_trails: true },
        });

    it("answers the world view and sends no request when the viewer blocked the profile", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });

        const response = await boundingBox(boundingBoxEvent());

        expect(await response.json()).toEqual(world);
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });

    it("forwards when revealed", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: blockedActor });
        remote();

        const response = await boundingBox(boundingBoxEvent("show_blocked=actor0000000002"));

        expect((await response.json()).has_trails).toBe(true);
        expect(mocks.fetchExternalJson).toHaveBeenCalledTimes(1);
    });

    it("forwards for a profile the viewer did not block", async () => {
        remote();

        expect(await (await boundingBox(boundingBoxEvent())).json()).toEqual({
            min_lat: 1,
            max_lat: 2,
            min_lon: 3,
            max_lon: 4,
            has_trails: true,
        });
    });

    it("never forwards when the actor lookup fails", async () => {
        mocks.getActorResponseForHandle.mockRejectedValue(new Error("lookup failed"));
        vi.spyOn(console, "warn").mockImplementation(() => {});

        const response = await boundingBox(boundingBoxEvent("show_blocked=actor0000000002"));

        expect(await response.json()).toEqual(world);
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });
});
