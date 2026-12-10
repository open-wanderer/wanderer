import type { RequestEvent } from "@sveltejs/kit";
import { describe, expect, it, vi } from "vitest";
import { GET } from "./+server";

function request(query = "", { token = "", headers = {} as Record<string, string>, upstream = new Response("file") } = {}) {
    const fetch = vi.fn(async (_url: string, _init?: RequestInit) => upstream);
    const url = new URL(`https://wanderer.example/api/v1/files/trails/abcdefghijklmno/photo.jpg${query}`);
    const event = {
        params: { collection: "trails", record: "abcdefghijklmno", file: "photo.jpg" },
        url,
        request: new Request(url, { headers }),
        locals: { pb: { authStore: { token }, buildURL: (path: string) => `http://db/${path}` } },
        fetch,
    } as unknown as RequestEvent;
    return { event, fetch };
}

describe("GET /api/v1/files", () => {
    it("asks the backend as the signed-in user", async () => {
        const { event, fetch } = request("", { token: "user-token" });
        await GET(event);
        expect(fetch.mock.calls[0][1]?.headers).toEqual({ Authorization: "Bearer user-token" });
    });

    it("sends no authorization for an anonymous request", async () => {
        const { event, fetch } = request();
        await GET(event);
        expect(fetch.mock.calls[0][1]?.headers).toEqual({});
    });

    it("forwards the thumb size and share token, and nothing else", async () => {
        const { event, fetch } = request("?thumb=600x0&share=token&other=1");
        await GET(event);
        expect(fetch.mock.calls[0][0]).toBe("http://db/api/files/trails/abcdefghijklmno/photo.jpg?thumb=600x0&share=token");
    });

    it("passes the backend's refusal on", async () => {
        const { event } = request("", { upstream: new Response("{}", { status: 404, headers: { "cache-control": "no-store" } }) });
        const response = await GET(event);
        expect(response.status).toBe(404);
        expect(response.headers.get("cache-control")).toBe("no-store");
    });

    it("lets the browser revalidate its copy", async () => {
        const since = "Thu, 10 Dec 2026 10:00:00 GMT";
        const { event, fetch } = request("", { headers: { "If-Modified-Since": since }, upstream: new Response(null, { status: 304 }) });
        const response = await GET(event);
        expect(fetch.mock.calls[0][1]?.headers).toEqual({ "If-Modified-Since": since });
        expect(response.status).toBe(304);
    });
});
