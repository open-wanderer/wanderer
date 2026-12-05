import type { RequestEvent } from "@sveltejs/kit";
import PocketBase from "pocketbase";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { Asset } from "#lib/models/asset.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import type { Waypoint } from "#lib/models/waypoint.ts";
import { PUT } from "../../routes/api/v1/assets/+server";
import { assets_create } from "./asset_store";
import { summit_logs_update } from "./summit_log_store";
import { currentUser } from "./user_store";
import { waypoints_update } from "./waypoint_store";

const user = { id: "user", actor: "actor0000000001", collectionId: "users", collectionName: "users", password: "unused" };
const trail = "trail0000000001";
const sourceTrail = "trail0000000002";
const asset = (id: string, file: string): Asset => ({
    id, file, author: user.actor, type: "photo", collectionId: "assets", collectionName: "assets",
    storage_mode: "copy", remote_status: "available",
});
const kept = asset("keep00000000001", "kept_abcdefghij.jpg");
const reused = asset("same00000000001", "original_abcdefghij.jpg");
const later = asset("more00000000001", "later_abcdefghij.jpg");
const unconfirmed = asset("pend00000000001", "pending_abcdefghij.jpg");
const photo = (record: Asset) => `/api/v1/files/assets/${record.id}/${record.file}`;

afterEach(() => { vi.unstubAllGlobals(); currentUser.set(null); });

describe.each(["waypoint", "summit_log"] as const)("%s upload reuse during an edit", target => {
    it.each(["file batch", "explicit link"] as const)("removes only the confirmed link after a %s error", async interruption => {
        const id = target === "waypoint" ? "point0000000001" : "entry0000000001";
        const metadataPath = target === "waypoint" ? `/api/v1/waypoint/${id}` : `/api/v1/summit-log/form/${id}`;
        const original = new File(["original bytes"], "original.jpg", { type: "image/jpeg" });
        const suffix = new File(["later bytes"], "later.jpg", { type: "image/jpeg" });
        const partial = interruption === "file batch";
        const baseline = { id, trail, author: user.actor, photos: [photo(kept)], lat: 47, lon: 8, date: "2026-11-09" };
        const pending = {
            ...baseline,
            photos: [photo(kept), photo(reused), photo(unconfirmed)],
            _photos: partial ? [original, suffix] : [original],
            _assetLinks: [reused.id, unconfirmed.id],
        };
        const linked = new Map([
            [id, new Set([kept])],
            [sourceTrail, new Set([reused, unconfirmed])],
        ]);
        const stored = () => [...linked.get(id)!].map(photo);
        const uploads: FormData[] = [];
        const explicitLinks: FormData[] = [];
        const deletes: string[] = [];
        const request = vi.fn<typeof fetch>(async (input, init) => {
            const url = new URL(String(input), "https://wanderer.example");
            if (url.pathname.startsWith("/api/v1/federation/")) return Response.json({ status: "not_federated" });
            if (url.pathname === metadataPath && init?.method === "POST") return Response.json({ ...baseline, photos: stored() });
            if (url.pathname === "/api/v1/assets" && init?.method === "PUT") {
                const body = init.body as FormData;
                if (body.has("assetIds")) {
                    explicitLinks.push(body);
                    return Response.json({ message: "Link interrupted" }, { status: 503 });
                }
                uploads.push(body);
                if (uploads.length === 1) {
                    // The file creates a link on this child; the original remains on a different target.
                    linked.get(id)!.add(reused);
                    return partial ? Response.json({
                        message: "Upload interrupted",
                        detail: { uploadedAssets: [reused], attachedAssets: [reused], completedFileCount: 1 },
                    }, { status: 503 }) : Response.json([reused]);
                }
                linked.get(id)!.add(later);
                return Response.json([later]);
            }
            if (url.pathname.startsWith("/api/v1/assets/") && init?.method === "DELETE") {
                deletes.push(url.pathname + url.search);
                const links = linked.get(url.searchParams.get(target) ?? "");
                for (const record of links ?? []) {
                    if (url.pathname.endsWith(`/${record.id}`)) links!.delete(record);
                }
                return Response.json({ acknowledged: true });
            }
            throw new Error(`Unexpected ${init?.method} ${url.pathname}`);
        });
        vi.stubGlobal("fetch", request);
        currentUser.set(user);

        const update = (old: Waypoint | SummitLog, draft: Waypoint | SummitLog) => target === "waypoint"
            ? waypoints_update(old as Waypoint, draft as Waypoint)
            : summit_logs_update(old as SummitLog, draft as SummitLog);
        const failure = await update(baseline, pending).catch(error => error);
        const cause = target === "waypoint" ? failure.detail.importError : failure;
        expect(cause).toMatchObject({ status: 503, message: partial ? "Upload interrupted" : "Link interrupted" });
        const saved: Waypoint | SummitLog = target === "waypoint" ? failure.detail.savedWaypoint : failure.detail.savedSummitLog;
        const remaining = failure.detail.remainingAttachments;
        expect(remaining._assetLinks).toEqual([reused.id, unconfirmed.id]);
        expect(remaining._photos?.[0]).toBe(partial ? suffix : undefined);
        expect(deletes).toEqual([]);
        expect(uploads).toHaveLength(1);

        // The editor drops both selections but retains their pending IDs. Only one actually linked.
        const result = await update(saved, { ...pending, ...remaining, photos: [photo(kept)] });
        expect(deletes).toEqual([`/api/v1/assets/${reused.id}?${target}=${id}`]);
        expect(saved.photos).toEqual([photo(kept), photo(reused)]);
        const expectedPhotos = partial ? [photo(kept), photo(later)] : [photo(kept)];
        expect(stored()).toEqual(expectedPhotos);
        expect(result.photos).toEqual(expectedPhotos);
        expect([...linked.get(sourceTrail)!].map(photo)).toEqual([photo(reused), photo(unconfirmed)]);
        expect(uploads.map(body => body.get(target))).toEqual(partial ? [id, id] : [id]);
        expect(uploads.map(body => (body.getAll("files") as File[]).map(file => file.name)))
            .toEqual(partial ? [["original.jpg", "later.jpg"], ["later.jpg"]] : [["original.jpg"]]);
        if (partial) expect(uploads[1].getAll("uploadKeys")).toEqual([uploads[0].getAll("uploadKeys")[1]]);
        expect(explicitLinks.map(body => body.getAll("assetIds"))).toEqual(partial ? [] : [[reused.id, unconfirmed.id]]);
    });
});

it.each(["nonempty", "empty"] as const)("preserves keyed upload progress with a %s second file", async second => {
    const empty = second === "empty";
    const forwarded: FormData[] = [];
    const backend = vi.fn<typeof fetch>(async (input, init) => {
        const path = new URL(String(input)).pathname;
        if (path === `/api/collections/trails/records/${trail}`) return Response.json({ id: trail, author: user.actor });
        if (path === "/assets/upload" && init?.method === "POST") {
            const body = init.body as FormData;
            forwarded.push(body);
            const file = body.get("file") as File;
            if (file.size === 0) return Response.json({ message: "Invalid asset upload form" }, { status: 400 });
            return Response.json(file.name === "first.jpg" ? kept : later);
        }
        throw new Error(`Unexpected backend request to ${path}`);
    });
    const pb = new PocketBase("https://backend.example");
    pb.authStore.save("caller-token");
    pb.beforeSend = (url, options) => ({ url, options: { ...options, fetch: backend } });
    const f = vi.fn<typeof fetch>((input, init) => PUT({
        request: new Request(new URL(String(input), "https://wanderer.example"), init),
        locals: { pb, user },
        fetch: backend,
    } as unknown as RequestEvent));
    const files = [
        new File(["first bytes"], "first.jpg", { type: "image/jpeg" }),
        new File(empty ? [] : ["later bytes"], "later.jpg", { type: "image/jpeg" }),
    ];

    const saving = assets_create(files, { trail }, f, user.actor);
    if (empty) {
        await expect(saving).rejects.toMatchObject({
            status: 400,
            message: "Invalid asset upload form",
            detail: { completedFileCount: 1, uploadedAssets: [kept], attachedAssets: [kept] },
        });
    } else {
        await expect(saving).resolves.toEqual([kept, later]);
    }
    expect(f).toHaveBeenCalledOnce();
    const body = f.mock.calls[0][1]!.body as FormData;
    const flag = empty ? [] : ["true"];
    expect(body.getAll("reuseExactPhoto")).toEqual(flag);
    const keys = body.getAll("uploadKeys");
    expect(keys).toHaveLength(2);
    expect(new Set(keys).size).toBe(2);
    expect(forwarded.map(part => part.get("uploadKey"))).toEqual(keys);
    expect(forwarded.map(part => part.getAll("reuseExactPhoto"))).toEqual([flag, flag]);
    const sent = forwarded.map(part => part.get("file") as File);
    expect(sent.map(file => [file.name, file.size])).toEqual([["first.jpg", 11], ["later.jpg", empty ? 0 : 11]]);
});
