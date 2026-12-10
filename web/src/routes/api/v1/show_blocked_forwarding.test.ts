import type { RequestEvent } from "@sveltejs/kit";
import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
    fetchExternalJson: vi.fn(),
    actor: { current: {} as Record<string, unknown> },
}));

vi.mock("#lib/util/activitypub_server_util.ts", () => ({
    getActorResponseForHandle: vi.fn(async () => ({ actor: mocks.actor.current })),
}));
vi.mock("#lib/util/secure_fetch_util.ts", async (original) => ({
    ...(await original<typeof import("#lib/util/secure_fetch_util.ts")>()),
    fetchExternalJson: mocks.fetchExternalJson,
}));
vi.mock("#lib/server/category_preference_filter.ts", () => ({
    withTrailPreferenceMeiliFilter: vi.fn(async (_event: unknown, filters: unknown[]) => filters),
}));

import { GET as commentsGet } from "./trail/[id]/comment/+server";
import { GET as listGet } from "./list/[id]/+server";
import { GET as trailGet } from "./trail/[id]/+server";
import { GET as feedGet } from "./profile/[handle]/feed/+server";
import { POST as listsPost } from "./profile/[handle]/lists/+server";
import { GET as statsGet } from "./profile/[handle]/stats/+server";
import { POST as trailsPost } from "./profile/[handle]/trails/+server";

const localActor = { id: "aaaaaaaaaaaaaaa", is_local: true, iri: "https://a.example/ap/users/ann", preferred_username: "ann", domain: "a.example" };
const remoteActor = { id: "bbbbbbbbbbbbbbb", is_local: false, iri: "https://remote.example/ap/users/bob", preferred_username: "bob", domain: "remote.example" };

function queryOf(path: string) {
    return new URL(path, "http://localhost").searchParams;
}

describe("proxies that forward the query to the backend unchanged", () => {
    it("trail/[id] keeps show_blocked and the other parameters", async () => {
        const send = vi.fn(async () => ({ id: "t", expand: {} }));
        const event = {
            params: { id: "trail0000000001" },
            url: new URL("http://localhost/api/v1/trail/trail0000000001?show_blocked=1&expand=x"),
            request: new Request("http://localhost/x"),
            locals: { pb: { send } },
            fetch: vi.fn(),
        } as unknown as RequestEvent;

        expect((await trailGet(event)).status).toBe(200);

        const [path] = send.mock.calls[0] as unknown as [string];
        expect(path.startsWith("/remote/trail/trail0000000001?")).toBe(true);
        const query = queryOf(path);
        expect(query.get("show_blocked")).toBe("1");
        expect(query.get("expand")).toBe("x");
    });

    it("list/[id] keeps show_blocked and the other parameters", async () => {
        const send = vi.fn(async () => ({ id: "l" }));
        const event = {
            params: { id: "list00000000001" },
            url: new URL("http://localhost/api/v1/list/list00000000001?show_blocked=1&expand=y"),
            locals: { pb: { send } },
            fetch: vi.fn(),
        } as unknown as RequestEvent;

        expect((await listGet(event)).status).toBe(200);

        const [path] = send.mock.calls[0] as unknown as [string];
        expect(path.startsWith("/remote/list/list00000000001?")).toBe(true);
        const query = queryOf(path);
        expect(query.get("show_blocked")).toBe("1");
        expect(query.get("expand")).toBe("y");
    });

    it("trail/[id]/comment keeps show_blocked and the other parameters", async () => {
        const send = vi.fn(async () => ({ items: [] }));
        const event = {
            params: { id: "trail0000000001" },
            url: new URL("http://localhost/api/v1/trail/trail0000000001/comment?show_blocked=1&page=2"),
            locals: { pb: { send } },
            fetch: vi.fn(),
        } as unknown as RequestEvent;

        expect((await commentsGet(event)).status).toBe(200);

        const [path] = send.mock.calls[0] as unknown as [string];
        expect(path.startsWith("/remote/trail/trail0000000001/comments?")).toBe(true);
        const query = queryOf(path);
        expect(query.get("show_blocked")).toBe("1");
        expect(query.get("page")).toBe("2");
    });
});

describe("local profile feed", () => {
    beforeEach(() => {
        mocks.actor.current = localActor;
    });

    function feedEvent(search: string) {
        const getList = vi.fn(async () => ({ items: [], page: 1, perPage: 10, totalItems: 0, totalPages: 0 }));
        const event = {
            params: { handle: "ann" },
            url: new URL(`http://localhost/api/v1/profile/ann/feed${search}`),
            locals: { pb: { collection: vi.fn(() => ({ getList })) } },
            fetch: vi.fn(),
        } as unknown as RequestEvent;
        return { event, getList };
    }

    it("asks PocketBase to reveal the author whose actor id show_blocked carries", async () => {
        const { event, getList } = feedEvent(`?page=1&perPage=10&show_blocked=${localActor.id}`);

        expect((await feedGet(event)).status).toBe(200);

        const [, , options] = getList.mock.calls[0] as unknown as [number, number, { query?: Record<string, string>; filter: string }];
        expect(options.query).toEqual({ show_blocked: localActor.id });
        expect(options.filter).toBe(`actor='${localActor.id}'`);
    });

    it("sends no show_blocked without it", async () => {
        const { event, getList } = feedEvent("?page=1&perPage=10");

        await feedGet(event);

        expect(JSON.stringify(getList.mock.calls[0])).not.toContain("show_blocked");
    });

    it.each(["1", "", "true", "AAAAAAAAAAAAAAA", "aaaaaaaaaaaaaaaa", "a' || '1'='1"])("does not forward %j, which is not an actor id", async (value) => {
        const { event, getList } = feedEvent(`?page=1&show_blocked=${encodeURIComponent(value)}`);

        await feedGet(event);

        expect(JSON.stringify(getList.mock.calls[0])).not.toContain("show_blocked");
    });
});

describe("local profile stats", () => {
    beforeEach(() => {
        mocks.actor.current = localActor;
    });

    function statsEvent(search: string) {
        const getFullList = vi.fn(async () => []);
        const event = {
            params: { handle: "ann" },
            url: new URL(`http://localhost/api/v1/profile/ann/stats${search}`),
            locals: { pb: { collection: vi.fn(() => ({ getFullList })) } },
            fetch: vi.fn(),
        } as unknown as RequestEvent;
        return { event, getFullList };
    }

    it("asks PocketBase to reveal on the summit log and completed trail requests", async () => {
        const { event, getFullList } = statsEvent(`?show_blocked=${localActor.id}&startDate=2026-01-01`);

        expect((await statsGet(event)).status).toBe(200);

        // subcategories, summit logs, completed trails
        expect(getFullList).toHaveBeenCalledTimes(3);
        const [, summitLogs, completedTrails] = getFullList.mock.calls as unknown as [unknown, [{ query?: Record<string, string> }], [{ query?: Record<string, string> }]];
        expect(summitLogs[0].query).toEqual({ show_blocked: localActor.id });
        expect(completedTrails[0].query).toEqual({ show_blocked: localActor.id });
    });

    it.each(["1", "", "AAAAAAAAAAAAAAA"])("does not forward %j, which is not an actor id", async (value) => {
        const { event, getFullList } = statsEvent(`?show_blocked=${encodeURIComponent(value)}&startDate=2026-01-01`);

        await statsGet(event);

        expect(JSON.stringify(getFullList.mock.calls)).not.toContain("show_blocked");
    });

    it("sends no show_blocked without it", async () => {
        const { event, getFullList } = statsEvent("?startDate=2026-01-01");

        await statsGet(event);

        expect(JSON.stringify(getFullList.mock.calls)).not.toContain("show_blocked");
    });
});

describe("local profile trails and lists search", () => {
    beforeEach(() => {
        mocks.actor.current = localActor;
        mocks.fetchExternalJson.mockReset();
    });

    it.each([
        ["trails", trailsPost],
        ["lists", listsPost],
    ] as const)("%s keep the request URL intact for the Meilisearch wrapper and stay on the instance", async (kind, post) => {
        const search = vi.fn(async () => ({ hits: [] }));
        const url = new URL(`http://localhost/api/v1/profile/ann/${kind}?show_blocked=ccccccccccccccc`);
        const event = {
            params: { handle: "ann" },
            url,
            request: new Request(url, { method: "POST", body: JSON.stringify({ q: "a" }) }),
            locals: { ms: { index: vi.fn(() => ({ search })) } },
            fetch: vi.fn(),
        } as unknown as RequestEvent;

        expect((await post(event)).status).toBe(200);

        expect(event.url.searchParams.get("show_blocked")).toBe("ccccccccccccccc");
        expect(search).toHaveBeenCalledOnce();
        expect(mocks.fetchExternalJson).not.toHaveBeenCalled();
    });
});

describe("remote profile routes never forward show_blocked", () => {
    beforeEach(() => {
        mocks.actor.current = remoteActor;
        mocks.fetchExternalJson.mockReset();
    });

    function remoteUrl() {
        return mocks.fetchExternalJson.mock.calls[0][0] as string;
    }

    it.each([
        ["feed", feedGet, { items: [] }],
        ["stats", statsGet, []],
    ] as const)("%s drops it and keeps the other parameters", async (kind, get, body) => {
        mocks.fetchExternalJson.mockResolvedValue({ status: 200, ok: true, json: body });
        const url = new URL(`http://localhost/api/v1/profile/bob/${kind}?page=2&show_blocked=1&startDate=2026-01-01`);
        const event = { params: { handle: "bob@remote.example" }, url, locals: {}, fetch: vi.fn() } as unknown as RequestEvent;

        expect((await get(event)).status).toBe(200);

        const forwarded = remoteUrl();
        expect(forwarded.startsWith(`https://remote.example/api/v1/profile/bob/${kind}?`)).toBe(true);
        expect(forwarded).not.toContain("show_blocked");
        const query = queryOf(forwarded);
        expect(query.get("page")).toBe("2");
        expect(query.get("startDate")).toBe("2026-01-01");
    });

    it.each([
        ["trails", trailsPost],
        ["lists", listsPost],
    ] as const)("%s drops it and keeps the other parameters", async (kind, post) => {
        mocks.fetchExternalJson.mockResolvedValue({ status: 200, ok: true, json: { hits: [] } });
        const url = new URL(`http://localhost/api/v1/profile/bob/${kind}?a=b&show_blocked=ccccccccccccccc`);
        const event = {
            params: { handle: "bob@remote.example" },
            url,
            request: new Request(url, { method: "POST", body: JSON.stringify({ q: "a" }) }),
            locals: {},
            fetch: vi.fn(),
        } as unknown as RequestEvent;

        expect((await post(event)).status).toBe(200);

        expect(remoteUrl()).toBe(`https://remote.example/api/v1/profile/bob/${kind}?a=b`);
    });
});
