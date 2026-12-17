import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import type { RequestEvent } from "@sveltejs/kit";
import type { Handle } from "@sveltejs/kit/hooks";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const publicEnv = vi.hoisted(() => ({ PUBLIC_POCKETBASE_URL: "", PUBLIC_PRIVATE_INSTANCE: undefined, PUBLIC_DISABLE_SIGNUP: undefined }));
vi.mock("$app/env/public", () => publicEnv);
vi.mock("$app/env/private", () => ({ MEILI_URL: "http://127.0.0.1:7700", ORIGIN: undefined }));
vi.mock("svelte-i18n", () => ({ locale: { set: vi.fn() } }));
// Isolate the auth hook from sequence's framework-owned request context.
vi.mock("@sveltejs/kit/hooks", () => ({ sequence: (...handlers: Handle[]) => handlers[3] }));

import { handle } from "./hooks.server";

const user = { id: "session-user", collectionName: "users", collectionId: "users" };
const token = `header.${Buffer.from(JSON.stringify({ exp: Math.floor(Date.now() / 1000) + 3600 })).toString("base64url")}.signature`;
const sessionCookie = `pb_auth=${encodeURIComponent(JSON.stringify({ token, record: user }))}`;
const meiliCookie = () => `search-token|${user.id}|1|${Date.now() + 3_600_000}`;

const refusal = {
    status: 403,
    message: "This account is suspended.",
    data: { account: { code: "account_suspended", message: "This account is suspended." } },
};

const PATHS = {
    apiToken: "/auth/token",
    searchToken: "/search/token",
    refresh: "/api/collections/users/auth-refresh",
};

// The backend refuses a request that carries a session with the coded 403 at
// the named path; a request without a session is never refused.
type RefusedAt = keyof typeof PATHS | null;

describe("auth hook with a suspended user", () => {
    let server: Server;
    let refusedAt: RefusedAt;
    let rejectedKey: boolean;
    let otherRefusal: boolean;

    beforeAll(async () => {
        server = createServer(async (req, res) => {
            for await (const _ of req) { /* drain */ }
            const path = req.url!.split("?")[0];
            const signedIn = Boolean(req.headers.authorization);
            res.setHeader("content-type", "application/json");
            const refuse = (body: unknown, status: number) => {
                res.writeHead(status);
                res.end(JSON.stringify(body));
            };
            if (path === PATHS.apiToken) {
                if (rejectedKey) return refuse({ status: 401, message: "Invalid token", data: {} }, 401);
                if (refusedAt === "apiToken") return refuse(refusal, 403);
                return res.end(JSON.stringify({ token, record: user }));
            }
            if (signedIn && path === PATHS.searchToken && refusedAt === "searchToken") return refuse(refusal, 403);
            if (path === PATHS.refresh) {
                if (refusedAt === "refresh") return refuse(refusal, 403);
                if (otherRefusal) return refuse({ status: 403, message: "Forbidden", data: {} }, 403);
                return res.end(JSON.stringify({ token, record: user }));
            }
            if (path === PATHS.searchToken) return res.end(JSON.stringify({ token: "search-token" }));
            res.end(JSON.stringify({ items: [{ id: "row", user: user.id }] }));
        });
        await new Promise<void>(resolve => server.listen(0, "127.0.0.1", resolve));
        publicEnv.PUBLIC_POCKETBASE_URL = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
    });

    afterAll(() => {
        server.closeAllConnections();
        return new Promise<void>((resolve, reject) => server.close(err => err ? reject(err) : resolve()));
    });

    beforeEach(() => {
        refusedAt = null;
        rejectedKey = false;
        otherRefusal = false;
    });

    function request({ path, method = "GET", cookie, meili, authorization, isDataRequest = false, contentType }: {
        path: string; method?: string; cookie?: string; meili?: string; authorization?: string; isDataRequest?: boolean; contentType?: string;
    }) {
        const url = new URL(path, "http://wanderer.example");
        const headers: Record<string, string> = {};
        if (cookie) headers.cookie = cookie;
        if (authorization) headers.Authorization = authorization;
        if (contentType) headers["content-type"] = contentType;
        const event = {
            url,
            request: new Request(url, { method, headers, body: method === "GET" ? undefined : "a=b" }),
            route: { id: path },
            isDataRequest,
            cookies: { get: vi.fn(() => meili), set: vi.fn(), delete: vi.fn() },
            getClientAddress: () => "192.0.2.1",
            fetch,
            locals: {},
        } as unknown as RequestEvent;
        return { event, resolve: vi.fn(async () => new Response("resolved")) };
    }

    const session = { cookie: sessionCookie };
    // Where the backend can refuse a session: the search token is asked first
    // unless the browser still holds a valid one, then the session is refreshed.
    const places: [string, RefusedAt, { meili?: string }][] = [
        ["search token", "searchToken", {}],
        ["session refresh", "refresh", { meili: meiliCookie() }],
    ];

    function expectDeleted(event: RequestEvent) {
        expect(event.cookies.delete).toHaveBeenCalledWith("pb_auth", { path: "/" });
        expect(event.cookies.delete).toHaveBeenCalledWith("meilisearch_token", { path: "/" });
        expect(event.cookies.delete).toHaveBeenCalledTimes(2);
    }

    describe.each(places)("refused at the %s", (_name, place, extra) => {
        beforeEach(() => {
            refusedAt = place;
        });

        it("redirects a page request to the login page and deletes both cookies", async () => {
            const { event, resolve } = request({ path: "/trails", ...session, ...extra });

            await expect(handle({ event, resolve })).rejects.toMatchObject({ status: 302, location: "/login?suspended=1" });

            expect(resolve).not.toHaveBeenCalled();
            expectDeleted(event);
            expect(event.locals.user).toBeUndefined();
        });

        it("redirects a data request of the router in the same way", async () => {
            const { event, resolve } = request({ path: "/trails/__data.json", isDataRequest: true, ...session, ...extra });

            await expect(handle({ event, resolve })).rejects.toMatchObject({ status: 302, location: "/login?suspended=1" });

            expect(resolve).not.toHaveBeenCalled();
            expectDeleted(event);
        });

        it.each([
            ["a GET", "GET", undefined],
            ["a POST of a form", "POST", "application/x-www-form-urlencoded"],
        ])("answers %s below /api with the coded 403 and deletes both cookies", async (_label, method, contentType) => {
            const { event, resolve } = request({ path: "/api/v1/trail", method, contentType, ...session, ...extra });

            const response = await handle({ event, resolve });

            expect(resolve).not.toHaveBeenCalled();
            expect(response.status).toBe(403);
            expect(response.headers.get("x-account-suspended")).toBe("1");
            const body = await response.json();
            expect(body.data.account.code).toBe("account_suspended");
            expect(body.detail.data.account.code).toBe("account_suspended");
            const cookies = response.headers.getSetCookie();
            expect(cookies).toHaveLength(2);
            for (const name of ["pb_auth", "meilisearch_token"]) {
                const line = cookies.find(c => c.startsWith(`${name}=;`));
                expect(line, name).toBeDefined();
                expect(line).toContain("Path=/");
                expect(line).toContain("Max-Age=0");
            }
            expect(event.locals.user).toBeUndefined();
        });

        it("lets the next request without cookies through, to / and to the login page", async () => {
            for (const path of ["/", "/login?suspended=1"]) {
                const { event, resolve } = request({ path });

                const response = await handle({ event, resolve });

                expect(await response.text(), path).toBe("resolved");
                expect(resolve).toHaveBeenCalledOnce();
                expect(event.cookies.delete).not.toHaveBeenCalled();
            }
        });
    });

    describe("API keys", () => {
        const authorization = "Bearer wanderer_key_valid";

        it("answers 403 with the code and no cookie for the key of a suspended user", async () => {
            refusedAt = "apiToken";
            const { event, resolve } = request({ path: "/api/v1/trail", authorization });

            const response = await handle({ event, resolve });

            expect(resolve).not.toHaveBeenCalled();
            expect(response.status).toBe(403);
            expect((await response.json()).data.account.code).toBe("account_suspended");
            expect(response.headers.get("set-cookie")).toBeNull();
            expect(response.headers.get("x-account-suspended")).toBeNull();
            expect(event.cookies.delete).not.toHaveBeenCalled();
            expect(event.cookies.set).not.toHaveBeenCalled();
        });

        it("keeps answering 401 for a key that is not valid", async () => {
            rejectedKey = true;
            const { event, resolve } = request({ path: "/api/v1/trail", authorization });

            const response = await handle({ event, resolve });

            expect(response.status).toBe(401);
            expect(await response.json()).toEqual({ message: "invalid_token" });
            expect(response.headers.get("set-cookie")).toBeNull();
        });
    });

    it("treats a 403 without the code as before: the request goes on signed out", async () => {
        otherRefusal = true;
        const { event, resolve } = request({ path: "/trails", meili: meiliCookie(), ...session });

        const response = await handle({ event, resolve });

        expect(await response.text()).toBe("resolved");
        expect(event.locals.user).toBeNull();
        expect(event.cookies.delete).toHaveBeenCalledWith("meilisearch_token", { path: "/" });
        expect(event.cookies.delete).not.toHaveBeenCalledWith("pb_auth", expect.anything());
    });

    it("does not end the session of a user who is not suspended", async () => {
        const { event, resolve } = request({ path: "/trails", meili: meiliCookie(), ...session });

        const response = await handle({ event, resolve });

        expect(await response.text()).toBe("resolved");
        expect(event.locals.user).toMatchObject({ id: user.id });
        expect(event.cookies.delete).not.toHaveBeenCalled();
    });
});
