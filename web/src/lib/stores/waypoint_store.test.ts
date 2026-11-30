import { afterEach, expect, it, vi } from "vitest";
import type { AuthRecord } from "pocketbase";
import { Trail } from "#lib/models/trail.ts";
import { Waypoint } from "#lib/models/waypoint.ts";
import { copyTrailEditorValues } from "#lib/util/trail_editor_util.ts";
import { trails_update } from "./trail_store";
import { currentUser } from "./user_store";
import { waypoints_create, waypoints_update } from "./waypoint_store";

const user: AuthRecord = { id: "user", actor: "actor", collectionId: "users", collectionName: "users" };
const waypointID = "waypoint0000001";
const assetID = "asset0000000001";
const linkedID = "linked000000001";
const photo = `/api/v1/files/assets/${assetID}/saved.jpg`;
function photoWaypoint() {
    const waypoint = new Waypoint(47, 8, { trail: "trail" });
    waypoint._assetLinks = [linkedID];
    waypoint.photos = [`/api/v1/assets/${linkedID}/file`];
    return waypoint;
}
function savedWaypoint() { return { id: waypointID, trail: "trail", lat: 47, lon: 8 }; }
const failed = () => Response.json({ message: "Unavailable" }, { status: 502 });
afterEach(() => { vi.unstubAllGlobals(); currentUser.set(null); });

it("counts saved links even when the asset record was not expanded", async () => {
    const request = vi.fn()
        .mockResolvedValueOnce(Response.json(savedWaypoint()))
        .mockResolvedValueOnce(failed())
        .mockResolvedValueOnce(Response.json({ ...savedWaypoint(), expand: { waypoint_assets_via_waypoint: [{ asset: assetID }] } }));
    await expect(waypoints_create(photoWaypoint(), request, user)).rejects.toMatchObject({
        message: "asset_import_partial_failure", detail: { savedWaypoint: { id: waypointID } },
    });
    expect(request).toHaveBeenCalledTimes(3);
    expect(request.mock.calls.some(([, options]) => options?.method === "DELETE")).toBe(false);
});

it("does not delete a waypoint whose saved attachments cannot be checked", async () => {
    const request = vi.fn()
        .mockResolvedValueOnce(Response.json(savedWaypoint()))
        .mockResolvedValueOnce(failed())
        .mockResolvedValueOnce(Response.json({ message: "Unavailable" }, { status: 503 }));
    await expect(waypoints_create(photoWaypoint(), request, user)).rejects.toMatchObject({
        message: "asset_import_cleanup_failed", detail: { savedWaypoint: { id: waypointID }, importError: { status: 502 } },
    });
    expect(request).toHaveBeenCalledTimes(3);
    expect(request.mock.calls.some(([, options]) => options?.method === "DELETE")).toBe(false);
});

it("reports cleanup failure without losing the original import error", async () => {
    const request = vi.fn()
        .mockResolvedValueOnce(Response.json(savedWaypoint()))
        .mockResolvedValueOnce(failed())
        .mockResolvedValueOnce(Response.json(savedWaypoint()))
        .mockResolvedValueOnce(Response.json({ message: "Unavailable" }, { status: 503 }));
    await expect(waypoints_create(photoWaypoint(), request, user)).rejects.toMatchObject({
        message: "asset_import_cleanup_failed",
        detail: { savedWaypoint: { id: waypointID }, importError: { status: 502 }, cleanupError: { status: 503 } },
    });
});

it("keeps an intentionally photo-free waypoint", async () => {
    const request = vi.fn().mockResolvedValueOnce(Response.json(savedWaypoint()));
    await expect(waypoints_create(new Waypoint(47, 8), request, user)).resolves.toMatchObject({ id: waypointID, photos: [] });
    expect(request).toHaveBeenCalledOnce();
});

it("does not attempt cleanup when waypoint creation itself fails", async () => {
    const request = vi.fn().mockResolvedValueOnce(Response.json({ message: "Conflict" }, { status: 400 }));
    await expect(waypoints_create(photoWaypoint(), request, user)).rejects.toMatchObject({ status: 400 });
    expect(request).toHaveBeenCalledOnce();
});

it("keeps the waypoint and its old photo when replacement linking fails", async () => {
    currentUser.set(user as never);
    const old = new Waypoint(47, 8, { id: waypointID, trail: "trail", photos: [photo] });
    const updated = photoWaypoint(); updated.id = waypointID;
    const request = vi.fn().mockResolvedValueOnce(Response.json(savedWaypoint())).mockResolvedValueOnce(failed());
    vi.stubGlobal("fetch", request);
    await expect(waypoints_update(old, updated)).rejects.toMatchObject({ message: "asset_import_failed", detail: { savedWaypoint: { photos: [photo] } } });
    expect(request).toHaveBeenCalledTimes(2);
    expect(request.mock.calls.some(([, options]) => options?.method === "DELETE")).toBe(false);
});

it("replays a replacement with the same key after copying the waypoint editor state", async () => {
    currentUser.set(user as never);
    const before = Object.assign(new Trail("Outing", { id: "trail", public: false, photos: [] }), {
        author: user.actor,
        expand: { waypoints_via_trail: [new Waypoint(47, 8, { id: waypointID, trail: "trail", photos: [photo] })] },
    });
    const pending = copyTrailEditorValues(before);
    const picked = new File(["photo"], "replacement.jpg", { type: "image/jpeg" });
    Object.assign(pending.expand.waypoints_via_trail[0], { photos: [], _photos: [picked] });
    const receipts = new Map<string, { id: string; collectionId: string; type: string; file: string }>();
    const keys: string[] = [];
    const stored = [photo];
    const removed: string[] = [];
    const pointSnapshot = () => ({ ...savedWaypoint(), photos: [...stored] });
    const trailSnapshot = () => ({ ...before, expand: { waypoints_via_trail: [pointSnapshot()] } });
    const request = vi.fn(async (input: RequestInfo | URL, options?: RequestInit) => {
        const path = new URL(String(input), "https://a.example").pathname;
        if (path.includes("/api/v1/trail/")) return Response.json(trailSnapshot());
        if (path === `/api/v1/waypoint/${waypointID}`) return Response.json(pointSnapshot());
        if (path === `/api/v1/assets/${assetID}` && options?.method === "DELETE") {
            removed.push(assetID);
            stored.splice(stored.indexOf(photo), 1);
            return Response.json({ acknowledged: true });
        }
        if (path === "/api/v1/assets") {
            const form = options!.body as FormData;
            expect(form.get("waypoint")).toBe(waypointID);
            const [key] = form.getAll("uploadKeys") as string[];
            expect(key).toMatch(/^[0-9a-f]{32}$/);
            keys.push(key);
            const receipt = receipts.get(key);
            if (receipt) return Response.json([receipt]);
            const record = { id: `asset${String(receipts.size + 2).padStart(10, "0")}`, collectionId: "assets", type: "photo", file: picked.name };
            receipts.set(key, record);
            stored.push(`/api/v1/files/assets/${record.id}/${record.file}`);
            if (keys.length === 1) throw new TypeError("Reply lost after commit");
            return Response.json([record]);
        }
        throw new Error(`Unexpected ${options?.method} ${path}`);
    });
    vi.stubGlobal("fetch", request);
    await expect(trails_update(before, pending)).rejects.toMatchObject({ message: "asset_import_failed" });
    expect(stored).toHaveLength(2);
    expect(stored).toContain(photo);
    expect(removed).toEqual([]);
    const retry = copyTrailEditorValues(pending);
    expect(retry.expand.waypoints_via_trail[0]._photos?.[0]).toBe(picked);
    expect(retry.expand.waypoints_via_trail[0].photos).toEqual([]);
    const result = await trails_update(before, retry);
    expect(keys).toEqual([keys[0], keys[0]]);
    expect(receipts.size).toBe(1);
    expect(removed).toEqual([assetID]);
    expect(result.expand?.waypoints_via_trail?.[0].photos).toEqual(stored);
    expect(stored).toHaveLength(1);
});

it("drops only the rejected pick when a new empty waypoint is removed", async () => {
    const waypoint = new Waypoint(47, 8, { trail: "trail" });
    const first = new File(["photo"], "rejected.jpg", { type: "image/jpeg" });
    const next = new File(["photo"], "keep.jpg", { type: "image/jpeg" });
    waypoint._photos = [first, next];
    const request = vi.fn()
        .mockResolvedValueOnce(Response.json(savedWaypoint()))
        .mockResolvedValueOnce(Response.json({ code: "upload_key_conflict", message: "Photo was removed" }, { status: 409 }))
        .mockResolvedValueOnce(Response.json(savedWaypoint()))
        .mockResolvedValueOnce(Response.json({ acknowledged: true }));
    await expect(waypoints_create(waypoint, request, user)).rejects.toMatchObject({
        detail: { importError: { status: 409 } },
    });
    expect(waypoint._photos).toEqual([next]);
    expect(request.mock.calls[3][1]?.method).toBe("DELETE");
});

it("retries a transient link failure without uploading the saved photo again", async () => {
    const waypoint = photoWaypoint();
    waypoint._photos = [new File(["photo"], "saved.jpg", { type: "image/jpeg" })];
    const asset = { id: assetID, collectionId: "assets", type: "photo", file: "saved.jpg" };
    const request = vi.fn()
        .mockResolvedValueOnce(Response.json(savedWaypoint()))
        .mockResolvedValueOnce(Response.json([asset]))
        .mockResolvedValueOnce(failed())
        .mockResolvedValueOnce(Response.json({ ...savedWaypoint(), expand: { waypoint_assets_via_waypoint: [{ asset: assetID, expand: { asset } }] } }))
        .mockResolvedValueOnce(Response.json({ ...savedWaypoint(), photos: [photo] }))
        .mockResolvedValueOnce(Response.json([{ ...asset, id: linkedID, file: undefined }]));
    const failure = await waypoints_create(waypoint, request, user).catch(error => error);
    expect(failure.detail.savedWaypoint.id).toBe(waypointID);
    expect(failure.detail.remainingAttachments).toEqual({ _photos: undefined, _assetLinks: [linkedID] });
    currentUser.set(user as never); vi.stubGlobal("fetch", request);
    const retry = await waypoints_update(failure.detail.savedWaypoint, { ...failure.detail.savedWaypoint, ...failure.detail.remainingAttachments, photos: [...failure.detail.savedWaypoint.photos, ...waypoint.photos!] });
    expect(retry.photos).toHaveLength(2);
    expect(request.mock.calls.filter(([url]) => String(url) === "/api/v1/waypoint")).toHaveLength(1);
    expect(request.mock.calls.filter(([, options]) => (options?.body as FormData)?.has?.("files"))).toHaveLength(1);
});
