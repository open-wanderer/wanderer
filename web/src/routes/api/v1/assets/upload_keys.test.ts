import type { RequestEvent } from "@sveltejs/kit";
import PocketBase from "pocketbase";
import { expect, it, vi } from "vitest";
import { responseOverHttp } from "#lib/server/response_wire_test_util.ts";
import { PUT } from "./+server.ts";

const actor = "actor0000000001";
const trail = "trail0000000001";
const waypoint = "point0000000001";
const entry = "entry0000000001";
const selected = { id: "asset0000000001", author: actor };
const first = { id: "asset0000000002", author: actor };
const second = { id: "asset0000000003", author: actor };
const key = "0123456789abcdef0123456789abcdef";
const nextKey = "fedcba9876543210fedcba9876543210";
const thirdKey = "09fe0182456789abcd0123456789abcd";
const conflict = { code: "upload_key_conflict", message: "Upload key conflicts with an existing upload" };
const file = (name = "photo.png") => new File(["bytes"], name, { type: "image/png" });

function uploadForm() {
    const body = new FormData();
    body.append("trail", trail);
    return body;
}

function uploadEvent(body: FormData) {
    const writes: string[] = [];
    const keyed = vi.fn<(body: FormData) => Promise<Response>>();
    const backend = vi.fn<typeof fetch>(async (input, init) => {
        const { pathname } = new URL(String(input));
        if (pathname === "/assets/upload") {
            expect(init?.method).toBe("POST");
            expect(new Headers(init?.headers).get("Authorization")).toBe("caller-token");
            writes.push("keyed upload");
            return keyed(init?.body as FormData);
        }
        if (pathname.endsWith(`/trails/records/${trail}`)) return Response.json({ id: trail, author: actor });
        if (pathname.endsWith(`/waypoints/records/${waypoint}`)) return Response.json({ id: waypoint, trail });
        if (pathname.endsWith(`/summit_logs/records/${entry}`)) return Response.json({ id: entry, author: actor, trail });
        if (pathname.endsWith(`/assets/records/${selected.id}`)) return Response.json(selected);
        if (pathname.endsWith("/assets/records") && init?.method === "POST") {
            const legacy = init.body as FormData;
            expect(legacy.get("author")).toBe(actor);
            expect(legacy.getAll("reuseExactPhoto")).toEqual([]);
            writes.push("legacy upload");
            return Response.json(first);
        }
        if (pathname.endsWith("/trail_assets/records")) {
            if (init?.method === "POST") {
                const { asset } = JSON.parse(String(init.body));
                writes.push(`link ${asset}`);
                return Response.json({ asset });
            }
            return Response.json({ page: 1, perPage: 500, totalItems: 0, totalPages: 0, items: [] });
        }
        throw new Error(`Unexpected request to ${pathname}`);
    });
    const pb = new PocketBase("https://backend.example");
    pb.authStore.save("caller-token");
    pb.beforeSend = (url, options) => ({ url, options: { ...options, fetch: backend } });
    const request = new Request("https://wanderer.example/api/v1/assets", { method: "PUT", body });
    return { event: { request, locals: { pb, user: { actor } }, fetch: backend } as unknown as RequestEvent, backend, keyed, writes };
}

it.each([
    { reason: "absent file", files: [], keys: [key] },
    { reason: "too few keys", files: [file(), file()], keys: [key] },
    { reason: "too many keys", files: [file()], keys: [key, nextKey] },
    { reason: "uppercase key", files: [file()], keys: [key.toUpperCase()] },
    { reason: "empty key", files: [file()], keys: [""] },
    { reason: "wrong key length", files: [file()], keys: [`${key}\n`] },
    { reason: "malformed key", files: [file()], keys: [`g${key.slice(1)}`] },
    { reason: "duplicate keys", files: [file(), file()], keys: [key, key] },
    { reason: "key as a file part", files: [file()], keys: [file()] },
    { reason: "mixed file and string parts", files: [file(), "not a file"], keys: [key] },
])("rejects $reason before copying or creating any attachments", async ({ files, keys }) => {
    const body = uploadForm();
    body.append("assetIds", selected.id);
    for (const part of files) body.append("files", part);
    for (const part of keys) body.append("uploadKeys", part);
    const { event, backend } = uploadEvent(body);
    const response = await PUT(event);
    expect(response.status).toBe(400);
    expect(await response.json()).toEqual({ message: "uploadKeys must contain one distinct lowercase 32-hex key per file" });
    expect(backend).not.toHaveBeenCalled();
});

it.each([
    { reason: "repeated true", flags: ["true", "true"] },
    { reason: "repeated false", flags: ["false", "false"] },
    { reason: "conflicting flags", flags: ["true", "false"] },
    { reason: "empty value", flags: [""] },
    { reason: "uppercase value", flags: ["TRUE"] },
    { reason: "numeric value", flags: ["1"] },
    { reason: "whitespace", flags: ["true "] },
    { reason: "file-typed value", flags: [new File(["true"], "flag.txt", { type: "text/plain" })] },
    { reason: "missing keys", keys: [] },
    { reason: "missing files", files: [], keys: [] },
    { reason: "empty file", files: [file(), new File([], "empty.png", { type: "image/png" })], keys: [key, nextKey] },
    { reason: "mispaired keys", files: [file(), file()] },
    { reason: "duplicate keys", files: [file(), file()], keys: [key, key] },
    { reason: "text in files", files: [file(), "not a file"] },
])("rejects invalid exact-photo reuse before any attachment write ($reason)", async ({ flags = ["true"], files = [file()], keys = [key] }) => {
    const body = uploadForm();
    body.append("assetIds", selected.id);
    for (const part of flags) body.append("reuseExactPhoto", part);
    for (const part of files) body.append("files", part);
    for (const part of keys) body.append("uploadKeys", part);
    const { event, backend, keyed } = uploadEvent(body);
    keyed.mockImplementation(async () => Response.json(first));
    const response = await PUT(event);
    expect(response.status).toBe(400);
    expect(await response.json()).toEqual({ message: expect.any(String) });
    expect(backend).not.toHaveBeenCalled();
});

it.each([
    { flag: undefined, forwarded: [], assets: [first, second] },
    { flag: "false", forwarded: [], assets: [first, second] },
    { flag: "true", forwarded: ["true"], assets: [first, first] },
])("forwards opt-in per file without collapsing receipts (reuseExactPhoto=$flag)", async ({ flag, forwarded, assets }) => {
    const body = uploadForm();
    body.append("waypoint", waypoint);
    body.append("summit_log", entry);
    body.append("metadata", '{"caption":"On the trail"}');
    body.append("uploadKeys", key);
    body.append("uploadKeys", nextKey);
    body.append("files", file("first.png"));
    body.append("files", file("second.png"));
    if (flag !== undefined) body.append("reuseExactPhoto", flag);
    const { event, keyed, writes } = uploadEvent(body);
    keyed.mockResolvedValueOnce(Response.json(assets[0])).mockResolvedValueOnce(Response.json(assets[1]));
    const response = await PUT(event);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual(assets);
    expect(writes).toEqual(["keyed upload", "keyed upload"]);
    for (const [index, [sent]] of keyed.mock.calls.entries()) {
        expect(sent.getAll("reuseExactPhoto")).toEqual(forwarded);
        expect([...sent.keys()].filter((part) => part !== "reuseExactPhoto").sort())
            .toEqual(["file", "metadata", "summit_log", "trail", "uploadKey", "waypoint"]);
        expect(sent.get("uploadKey")).toBe([key, nextKey][index]);
        expect(sent.get("trail")).toBe(trail);
        expect(sent.get("waypoint")).toBe(waypoint);
        expect(sent.get("summit_log")).toBe(entry);
        expect(sent.get("metadata")).toBe('{"caption":"On the trail"}');
        expect(sent.get("file")).toMatchObject({ name: ["first.png", "second.png"][index], type: "image/png" });
    }
});

it("preserves the conflict code and counts a successful replay in the existing partial 409 shape", async () => {
    const body = uploadForm();
    body.append("assetIds", selected.id);
    for (const uploadKey of [key, nextKey, thirdKey]) {
        body.append("files", file());
        body.append("uploadKeys", uploadKey);
    }
    const { event, keyed, writes } = uploadEvent(body);
    // The backend returns the same asset shape for an already-committed file.
    keyed.mockResolvedValueOnce(Response.json(first)).mockResolvedValueOnce(Response.json(conflict, { status: 409 }));
    const response = await responseOverHttp(await PUT(event));
    expect(response.status).toBe(409);
    expect(await response.json()).toEqual({
        ...conflict,
        detail: { attachedAssets: [selected, first], uploadedAssets: [first], completedFileCount: 1 },
    });
    expect(writes).toEqual([`link ${selected.id}`, "keyed upload", "keyed upload"]);
});

it("keeps both successful opt-in occurrences in the partial 409 prefix when their asset IDs match", async () => {
    const body = uploadForm();
    body.append("assetIds", selected.id);
    body.append("reuseExactPhoto", "true");
    for (const uploadKey of [key, nextKey, thirdKey]) {
        body.append("files", file());
        body.append("uploadKeys", uploadKey);
    }
    const { event, keyed, writes } = uploadEvent(body);
    keyed.mockResolvedValueOnce(Response.json(first))
        .mockResolvedValueOnce(Response.json(first))
        .mockResolvedValueOnce(Response.json(conflict, { status: 409 }));
    const response = await responseOverHttp(await PUT(event));
    expect(response.status).toBe(409);
    expect(await response.json()).toEqual({
        ...conflict,
        detail: { attachedAssets: [selected, first, first], uploadedAssets: [first, first], completedFileCount: 2 },
    });
    expect(writes).toEqual([`link ${selected.id}`, "keyed upload", "keyed upload", "keyed upload"]);
    expect(keyed.mock.calls.map(([sent]) => sent.getAll("reuseExactPhoto"))).toEqual([["true"], ["true"], ["true"]]);
});

it("does not fall back to a raw create on a keyed conflict or missing backend route", async () => {
    for (const [status, json] of [[409, conflict], [404, { message: "Not found" }]] as const) {
        const body = uploadForm();
        body.append("files", file());
        body.append("uploadKeys", key);
        const { event, keyed, writes } = uploadEvent(body);
        keyed.mockResolvedValueOnce(Response.json(json, { status }));
        const response = await PUT(event);
        expect(response.status).toBe(status);
        const result = await response.json();
        if (status === 409) expect(result).toEqual(json);
        else expect(result).toMatchObject(json);
        expect(writes).toEqual(["keyed upload"]);
    }
});

it.each([undefined, "false"])("keeps legacy assetIds and uploads in order without keys (reuseExactPhoto=%s)", async (flag) => {
    const body = uploadForm();
    body.append("assetIds", selected.id);
    body.append("files", "legacy behavior ignores a string part");
    body.append("files", file());
    if (flag !== undefined) body.append("reuseExactPhoto", flag);
    const { event, writes, keyed } = uploadEvent(body);
    const response = await PUT(event);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual([selected, first]);
    expect(writes).toEqual([`link ${selected.id}`, "legacy upload", `link ${first.id}`]);
    expect(keyed).not.toHaveBeenCalled();
});

it("accepts explicit false with assetIds alone", async () => {
    const body = uploadForm();
    body.append("assetIds", selected.id);
    body.append("reuseExactPhoto", "false");
    const { event, writes, keyed } = uploadEvent(body);
    const response = await PUT(event);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual([selected]);
    expect(writes).toEqual([`link ${selected.id}`]);
    expect(keyed).not.toHaveBeenCalled();
});
