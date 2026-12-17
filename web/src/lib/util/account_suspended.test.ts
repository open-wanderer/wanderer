import { describe, expect, it, vi } from "vitest";
import { ClientResponseError } from "pocketbase";
import { APIError } from "./api_util";
import { endSessionOnSuspension, isAccountSuspended, isContentSuspended } from "./account_suspended";
import { POST as loginPOST } from "../../routes/api/v1/auth/login/+server";
import type { RequestEvent } from "@sveltejs/kit";

const accountBody = {
    status: 403,
    message: "This account is suspended.",
    data: { account: { code: "account_suspended", message: "This account is suspended." } },
};
const contentBody = {
    status: 403,
    message: "This content is not available.",
    data: { content: { code: "suspended", message: "This content is not available." } },
};

// The SDK builds its errors from the parsed body of the response, as `data`.
function clientError(status: number, body: unknown) {
    return new ClientResponseError({ url: "http://backend.example/api", status, data: body });
}

describe("isAccountSuspended", () => {
    it("recognises the code in a ClientResponseError", () => {
        expect(isAccountSuspended(clientError(403, accountBody))).toBe(true);
    });

    it("recognises the code in the APIError that the stores throw", () => {
        expect(isAccountSuspended(new APIError(403, accountBody.message, accountBody))).toBe(true);
        expect(isAccountSuspended(new APIError(403, accountBody.message, accountBody.data))).toBe(true);
    });

    it("recognises the code in the JSON a route answers with", async () => {
        const event = {
            request: new Request("https://local.example/api/v1/auth/login", {
                method: "POST",
                body: JSON.stringify({ username: "user", password: "correct horse" }),
            }),
            locals: { pb: { collection: () => ({ authWithPassword: async () => { throw clientError(403, accountBody); } }) } },
        } as unknown as RequestEvent;
        const response = await loginPOST(event);
        const body = await response.json();
        expect(response.status).toBe(403);
        expect(isAccountSuspended(body)).toBe(true);
        expect(isAccountSuspended(new APIError(response.status, body.message, body.detail))).toBe(true);
    });

    it.each([
        ["another code", clientError(403, { status: 403, message: "x", data: { account: { code: "other" } } })],
        ["no data", clientError(403, { status: 403, message: "Forbidden" })],
        ["empty data", clientError(403, { status: 403, message: "Forbidden", data: {} })],
        ["a 400", clientError(400, { ...accountBody, status: 400 })],
        ["a 401", new APIError(401, "Unauthorized", accountBody)],
        ["the content code", clientError(403, contentBody)],
        ["no detail", new APIError(403, "Forbidden")],
        ["wrong credentials", new APIError(400, "Failed to authenticate.", { status: 400, message: "Failed to authenticate.", data: {} })],
        ["a string", "account_suspended"],
        ["null", null],
        ["undefined", undefined],
    ])("does not recognise %s", (_name, value) => {
        expect(isAccountSuspended(value)).toBe(false);
    });
});

describe("isContentSuspended", () => {
    it("recognises the code in the shapes of a ClientResponseError and an APIError", () => {
        expect(isContentSuspended(clientError(403, contentBody))).toBe(true);
        expect(isContentSuspended(new APIError(403, contentBody.message, contentBody))).toBe(true);
        expect(isContentSuspended(new APIError(403, contentBody.message, contentBody.data))).toBe(true);
    });

    it.each([
        ["another code", new APIError(403, "x", { status: 403, data: { content: { code: "private" } } })],
        ["no data", new APIError(403, "Forbidden", { status: 403 })],
        ["a 404", new APIError(404, "Not found", contentBody)],
        ["the account code", clientError(403, accountBody)],
    ])("does not recognise %s", (_name, value) => {
        expect(isContentSuspended(value)).toBe(false);
    });
});

describe("endSessionOnSuspension", () => {
    function setup(answer: (url: string) => Response, pathname = "/trails") {
        const assign = vi.fn();
        const onEnd = vi.fn();
        const host = {
            fetch: vi.fn(async (input: RequestInfo | URL) => answer(String(input))) as unknown as typeof fetch,
            location: { assign, origin: "https://wanderer.example", pathname, href: `https://wanderer.example${pathname}` },
        };
        endSessionOnSuspension(host, onEnd);
        return { host, assign, onEnd };
    }

    function answerWith(status: number, headers: Record<string, string> = {}, url = "https://wanderer.example/api/v1/trail") {
        const response = new Response("{}", { status, headers });
        Object.defineProperty(response, "url", { value: url });
        return response;
    }

    it("clears the session and loads the login page for the answer that ended it, once", async () => {
        const { host, assign, onEnd } = setup(() => answerWith(403, { "x-account-suspended": "1" }));

        const first = await host.fetch("/api/v1/trail");
        await host.fetch("/api/v1/trail");

        expect(first.status).toBe(403);
        expect(onEnd).toHaveBeenCalledOnce();
        expect(assign).toHaveBeenCalledExactlyOnceWith("/login?suspended=1");
    });

    it.each([
        ["a 403 without the header", () => answerWith(403)],
        ["a 401 with the header", () => answerWith(401, { "x-account-suspended": "1" })],
        ["a 200", () => answerWith(200)],
        ["an answer of another origin", () => answerWith(403, { "x-account-suspended": "1" }, "https://other.example/api")],
    ])("passes %s untouched", async (_name, answer) => {
        const { host, assign, onEnd } = setup(answer);

        const response = await host.fetch("/api/v1/trail");

        expect(response.status).toBe(answer().status);
        expect(onEnd).not.toHaveBeenCalled();
        expect(assign).not.toHaveBeenCalled();
    });

    it("leaves the login page alone, which tells by itself", async () => {
        const { host, assign, onEnd } = setup(() => answerWith(403, { "x-account-suspended": "1" }), "/login");

        await host.fetch("/api/v1/auth/login");

        expect(onEnd).not.toHaveBeenCalled();
        expect(assign).not.toHaveBeenCalled();
    });
});
