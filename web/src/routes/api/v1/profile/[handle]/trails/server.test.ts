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

const localActor = { id: "actor0000000001", is_local: true };

import { POST } from "./+server";

function profileTrailsEvent(
    body: unknown,
    search: ReturnType<typeof vi.fn>,
    user?: { id: string },
    query = "",
) {
    return {
        params: { handle: "@hiker" },
        url: new URL(`http://localhost/api/v1/profile/@hiker/trails${query}`),
        request: new Request("http://localhost/api/v1/profile/@hiker/trails", {
            method: "POST",
            body: JSON.stringify(body),
        }),
        locals: {
            user,
            ms: { index: vi.fn(() => ({ search })) },
            pb: {
                filter: vi.fn(() => ""),
                collection: vi.fn(() => ({
                    getFullList: vi.fn(async () => []),
                })),
            },
        },
        fetch: vi.fn(),
    } as unknown as RequestEvent;
}

describe("profile trails endpoint", () => {
    beforeEach(() => {
        vi.clearAllMocks();
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: localActor });
    });

    it("sends no null filter entries for an anonymous visitor", async () => {
        const search = vi.fn(async () => ({ hits: [] }));
        const event = profileTrailsEvent(
            { q: "", options: { hitsPerPage: 12, page: 1 } },
            search,
        );

        const response = await POST(event);

        expect(response.status).toBe(200);
        expect(search).toHaveBeenCalledWith("", {
            hitsPerPage: 12,
            page: 1,
            filter: ["author = actor0000000001"],
        });
    });

    it("keeps a client filter alongside the author filter", async () => {
        const search = vi.fn(async () => ({ hits: [] }));
        const event = profileTrailsEvent(
            { q: "", options: { filter: "difficulty = 1" } },
            search,
        );

        await POST(event);

        expect(search).toHaveBeenCalledWith("", {
            filter: ["difficulty = 1", "author = actor0000000001"],
        });
    });

    it.each(["asc", "desc"])("passes through difficulty sorting and returns null for unrated trails (%s)", async (direction) => {
        const hits = [{ id: "unrated", difficulty: null }];
        const search = vi.fn(async () => ({ hits }));
        const options = {
            attributesToRetrieve: ["id", "difficulty"],
            sort: [`difficulty:${direction}`, "name:asc"],
            filter: "difficulty IS NULL",
        };

        const response = await POST(profileTrailsEvent({ q: "", options }, search));

        expect(search).toHaveBeenCalledWith("", {
            ...options,
            filter: ["difficulty IS NULL", "author = actor0000000001"],
        });
        expect(await response.json()).toEqual({ hits });
    });

    it("sends no null filter entries for a signed-in visitor", async () => {
        const search = vi.fn(async () => ({ hits: [] }));
        const event = profileTrailsEvent(
            { q: "", options: {} },
            search,
            { id: "user00000000001" },
        );

        await POST(event);

        expect(search).toHaveBeenCalledWith("", {
            filter: ["author = actor0000000001"],
        });
    });
});

describe("profile trails endpoint for a remote profile", () => {
    const viewerBlock = { id: "block000000001", created: "2026-12-01 10:00:00.000Z" };
    const remoteActor = {
        id: "actor0000000002",
        is_local: false,
        iri: "https://remote.example/ap/users/bob",
        preferred_username: "bob",
        domain: "remote.example",
    };
    const options = { hitsPerPage: 12, page: 1 };

    beforeEach(() => {
        vi.clearAllMocks();
        mocks.fetchExternalJson.mockResolvedValue({
            ok: true,
            status: 200,
            json: {
                hits: [
                    { id: "t1", thumbnail: "a.jpg", iri: "" },
                    { id: "t2", thumbnail: "b.jpg", iri: "" },
                ],
                totalHits: 2,
                totalPages: 1,
            },
        });
    });

    it("answers nothing and does not contact the other instance when the viewer blocked the profile", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: { ...remoteActor, viewer_block: viewerBlock } });

        const response = await POST(
            profileTrailsEvent({ q: "alps", options }, vi.fn(), { id: "user00000000001" }),
        );

        expect(response.status).toBe(200);
        expect(await response.json()).toMatchObject({
            hits: [],
            query: "alps",
            hitsPerPage: 12,
            page: 1,
            totalHits: 0,
            totalPages: 0,
        });
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });

    it("answers an offset page in the offset shape when the viewer blocked the profile", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: { ...remoteActor, viewer_block: viewerBlock } });

        const response = await POST(
            profileTrailsEvent({ q: "", options: { limit: 5, offset: 10 } }, vi.fn(), { id: "user00000000001" }),
        );

        expect(await response.json()).toMatchObject({ hits: [], limit: 5, offset: 10, estimatedTotalHits: 0 });
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });

    it("forwards without show_blocked and stamps every hit when the viewer reveals the profile", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: { ...remoteActor, viewer_block: viewerBlock } });

        const response = await POST(
            profileTrailsEvent(
                { q: "", options },
                vi.fn(),
                { id: "user00000000001" },
                "?show_blocked=actor0000000002&a=b",
            ),
        );

        const [url] = mocks.fetchExternalJson.mock.calls[0];
        expect(url).toBe("https://remote.example/api/v1/profile/bob/trails?a=b");
        const body = await response.json();
        expect(body.hits.map((hit: { viewer_block: unknown }) => hit.viewer_block)).toEqual([viewerBlock, viewerBlock]);
        expect(body.totalHits).toBe(2);
    });

    it("keeps the gate closed when show_blocked names another actor", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: { ...remoteActor, viewer_block: viewerBlock } });

        const response = await POST(
            profileTrailsEvent(
                { q: "", options },
                vi.fn(),
                { id: "user00000000001" },
                "?show_blocked=actor0000000009",
            ),
        );

        expect((await response.json()).hits).toEqual([]);
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });

    it("forwards untouched hits for a profile the viewer did not block", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: remoteActor });

        const response = await POST(profileTrailsEvent({ q: "", options }, vi.fn(), { id: "user00000000001" }));

        const body = await response.json();
        expect(mocks.fetchExternalJson).toHaveBeenCalledTimes(1);
        expect(body.hits).toHaveLength(2);
        expect(body.hits.every((hit: object) => !("viewer_block" in hit))).toBe(true);
    });
});
