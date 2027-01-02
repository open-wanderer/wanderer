import type { RequestEvent } from "@sveltejs/kit";
import PocketBase from "pocketbase";
import { expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { defaultLayout, trailColumns } from "#lib/models/trail_table.ts";
import { GET as list, POST } from "./+server";
import { GET, PUT, DELETE } from "./[id]/+server";

const id = "view00000000001";
const layout = { version: 1, columns: defaultLayout() };
const input = { name: "Alps", layout };
const update = { ...input, revision: 1 };
const view = { ...update, id, user: "alice", created: "2026-03-01", updated: "2026-03-01" };

function fixture(method: string, body?: unknown, response = Response.json(view)) {
    const pb = new PocketBase("https://pb.test");
    pb.authStore.save("test-token");
    const fetch = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) => response);
    const url = new URL(`https://wanderer.test/api/v1/trail-table-views/${id}?revision=1`);
    const event = {
        url, params: { id }, fetch, locals: { pb, user: { id: "alice" } },
        request: new Request(url, { method, body: JSON.stringify(body), headers: { "Content-Type": "application/json" } }),
    } as unknown as RequestEvent;
    return { event, fetch };
}

it("matches the column bounds tested by PocketBase", () => {
    const bounds = JSON.parse(readFileSync("../db/routes/testdata/trail_table_widths.json", "utf8"));
    expect(Object.fromEntries(trailColumns.map(c => [c.id, [c.min, c.max]]))).toEqual(bounds);
});

it("requires a user on every route", async () => {
    const { event, fetch } = fixture("POST", input);
    Reflect.deleteProperty(event.locals, "user");
    for (const handler of [list, GET, POST, PUT, DELETE]) {
        expect((await handler(event)).status).toBe(401);
    }
    expect(fetch).not.toHaveBeenCalled();
});

it("reads private records with the current account and ignores caller filters", async () => {
    const { event, fetch } = fixture("GET", undefined, Response.json({ items: [view], totalPages: 1 }));
    event.url.searchParams.set("filter", "user='other'");
    const response = await list(event);
    expect(await response.json()).toEqual([view]);
    expect(response.headers.get("cache-control")).toContain("no-store");
    const url = new URL(String(fetch.mock.calls[0][0]));
    expect(url.pathname).toBe("/api/collections/trail_table_views/records");
    expect(url.searchParams.get("filter")).toContain("alice");
    const one = fixture("GET");
    expect(await (await GET(one.event)).json()).toEqual(view);
    expect(String(one.fetch.mock.calls[0][0])).toContain(`/records/${id}`);
});

it("rejects stale requests even when the new account has no views", async () => {
    const { event, fetch } = fixture("GET", undefined, Response.json({ items: [], totalPages: 1 }));
    event.request.headers.set("X-Expected-User", "bob");
    for (const handler of [list, GET, PUT, DELETE]) {
        expect((await handler(event)).status).toBe(412);
    }
    expect(fetch).not.toHaveBeenCalled();
});

it("rejects a stale page's create request before writing to the new account", async () => {
    const { event, fetch } = fixture("POST", input);
    event.request.headers.set("X-Expected-User", "bob");
    expect((await POST(event)).status).toBe(412);
    expect(fetch).not.toHaveBeenCalled();
    event.request.headers.set("X-Expected-User", "alice");
    expect((await POST(event)).status).toBe(201);
});

it("sends a trimmed name, full layout and user token to the transactional route", async () => {
    const { event, fetch } = fixture("POST", { ...input, name: " Alps " });
    expect((await POST(event)).status).toBe(201);
    const [url, options] = fetch.mock.calls[0];
    expect(String(url)).toBe("https://pb.test/trail-table-views");
    expect(new Headers(options?.headers).get("Authorization")).toBe("test-token");
    expect(JSON.parse(String(options?.body))).toEqual(input);
});

it("passes the revision on replacement and deletion and preserves conflicts", async () => {
    const { event, fetch } = fixture("PUT", update, Response.json({ message: "changed", data: {} }, { status: 409 }));
    expect((await PUT(event)).status).toBe(409);
    expect(JSON.parse(String(fetch.mock.calls[0][1]?.body))).toEqual(update);
    const remove = fixture("DELETE", undefined, new Response(null, { status: 204 }));
    expect((await DELETE(remove.event)).status).toBe(204);
    expect(String(remove.fetch.mock.calls[0][0])).toBe(`https://pb.test/trail-table-views/${id}?revision=1`);
    remove.event.url.search = "";
    expect((await DELETE(remove.event)).status).toBe(400);
});

it("rejects malformed or out-of-scope data before contacting PocketBase", async () => {
    const invalid = fixture("DELETE");
    for (const value of ["0x1", "1.00000000000000001", "1e0", "0", "-1", "9007199254740992"]) {
        invalid.event.url.searchParams.set("revision", value);
        expect((await DELETE(invalid.event)).status).toBe(400);
    }
    invalid.event.params.id = "abc";
    expect((await GET(invalid.event)).status).toBe(400);
    expect(invalid.fetch).not.toHaveBeenCalled();
    const form = fixture("POST", input);
    form.event.request.headers.set("content-type", "text/plain");
    expect((await POST(form.event)).status).toBe(415);
    expect(form.fetch).not.toHaveBeenCalled();
    const name = layout.columns[0];
    for (const patch of [
        { user: "bob" }, { name: " " }, { revision: 0 }, { revision: undefined },
        { layout: { ...layout, version: 2 } }, { layout: { ...layout, sort: "name" } },
        ...[[], [name, name], [{ ...name, visible: false }], [{ ...name, width: 641 }],
            [{ ...name, filter: {} }], [name, { id: "unknown", visible: true }],
        ].map(columns => ({ layout: { version: 1, columns } })),
    ]) {
        const { event, fetch } = fixture("PUT", { ...update, ...patch });
        expect((await PUT(event)).status).toBe(400);
        expect(fetch).not.toHaveBeenCalled();
    }
});
