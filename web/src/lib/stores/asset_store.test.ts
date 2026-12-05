import { afterEach, expect, it, vi } from "vitest";
import { assets_attach_to_target, assets_create, assets_delete_removed } from "./asset_store";

const asset = { id: "photo0000000001", collectionId: "assets", collectionName: "assets", type: "photo", author: "actor", file: "photo.jpg" };
const photo = `/api/v1/files/assets/${asset.id}/photo.jpg`;
afterEach(() => vi.unstubAllGlobals());

it("keeps omitted photos and removes an explicitly cleared selection", async () => {
    const request = vi.fn(async () => Response.json({ acknowledged: true }));
    vi.stubGlobal("fetch", request);
    await assets_delete_removed([photo], undefined, { trail: "trail" });
    expect(request).not.toHaveBeenCalled();
    await assets_delete_removed([photo], [], { trail: "trail" });
    expect(request).toHaveBeenCalledWith(`/api/v1/assets/${asset.id}?trail=trail`, { method: "DELETE" });
});

it("retains uploaded photos and completion information after linking fails", async () => {
    const request = vi.fn(async (_url: RequestInfo | URL, init?: RequestInit) => (init!.body as FormData).has("files")
        ? Response.json([asset])
        : Response.json({ message: "link unavailable" }, { status: 503 }));
    const error = await assets_attach_to_target({ files: [new File(["photo"], "photo.jpg")], assetIds: ["source000000001"], target: { trail: "trail" }, f: request }).catch((error) => error);
    expect(error.detail).toMatchObject({ attachedPhotos: [photo], completedAttachments: { files: true, assetIds: false } });
    expect((request.mock.calls[1][1]?.body as FormData).has("uploadKeys")).toBe(false);
    expect(request.mock.calls.map(([, init]) => (init!.body as FormData).getAll("reuseExactPhoto"))).toEqual([["true"], []]);
});

it("does not send an upload request for an empty selection", async () => {
    const request = vi.fn(async () => Response.json([]));
    expect(await assets_create([], { trail: "trail" }, request)).toEqual([]);
    expect(request).not.toHaveBeenCalled();
});

it("keeps repeated response IDs positional and projects one photo", async () => {
    const file = new File(["photo"], "photo.jpg", { type: "image/jpeg" });
    const files = [file, file];
    const target = { trail: "trail" };
    // Synthetic receipts exercise the consumer, not same-target link sharing.
    const f = async () => Response.json([asset, asset]);
    expect(await assets_create(files, target, f)).toEqual([asset, asset]);
    expect(await assets_attach_to_target({ files, target, f })).toEqual([photo]);
});

it("keeps a repeated-ID error prefix positional and resends only the unfinished file on retry", async () => {
    const first = new File(["first bytes"], "photo.jpg", { type: "image/jpeg" });
    const last = new File(["last bytes"], "last.jpg", { type: "image/jpeg" });
    const lastAsset = { ...asset, id: "photo0000000002", file: "last.jpg" };
    const target = { trail: "trail" };
    const f = vi.fn(async (_url: RequestInfo | URL, _init?: RequestInit) => Response.json([lastAsset]));
    f.mockResolvedValueOnce(Response.json({
        message: "Upload interrupted",
        detail: { uploadedAssets: [asset, asset], attachedAssets: [asset, asset], completedFileCount: 2 },
    }, { status: 503 }));

    await expect(assets_attach_to_target({ files: [first, first, last], target, f })).rejects.toMatchObject({
        status: 503,
        message: "Upload interrupted",
        detail: {
            uploadedAssets: [asset, asset],
            attachedAssets: [asset, asset],
            completedFileCount: 2,
            completedAttachments: { files: false, uploadedFiles: 2, assetIds: false },
            attachedPhotos: [photo],
        },
    });
    expect(f).toHaveBeenCalledOnce();
    expect(await assets_create([last], target, f)).toEqual([lastAsset]);

    const [initial, retry] = f.mock.calls.map(([, init]) => init!.body as FormData);
    const keys = initial.getAll("uploadKeys");
    expect(keys).toHaveLength(3);
    expect(new Set(keys).size).toBe(3);
    expect(retry.getAll("uploadKeys")).toEqual([keys[2]]);
    const parts = (body: FormData) => Promise.all((body.getAll("files") as File[])
        .map(async (file) => [file.name, await file.text()]));
    expect(await parts(initial)).toEqual([["photo.jpg", "first bytes"], ["photo.jpg", "first bytes"], ["last.jpg", "last bytes"]]);
    expect(await parts(retry)).toEqual([["last.jpg", "last bytes"]]);
    expect([initial, retry].map(body => body.getAll("reuseExactPhoto"))).toEqual([["true"], ["true"]]);
});

it("gives equal-byte picks distinct keys and retains suffix keys after acknowledging one occurrence", async () => {
    const first = new File(["same bytes"], "same.jpg", { type: "image/jpeg" });
    const anotherPick = new File(["same bytes"], "same.jpg", { type: "image/jpeg" });
    const attempts: string[][] = [];
    let created = 0;
    const target = { trail: "trail" };
    const request = async (_url: RequestInfo | URL, init?: RequestInit) => {
        const body = init!.body as FormData;
        const keys = body.getAll("uploadKeys") as string[];
        const files = body.getAll("files") as File[];
        expect(keys).toHaveLength(files.length);
        expect(new Set(keys).size).toBe(files.length);
        expect(keys.every(key => /^[0-9a-f]{32}$/.test(key))).toBe(true);
        attempts.push(keys);
        const saved = files.slice(0, attempts.length === 1 ? 1 : files.length)
            .map(file => ({ ...asset, id: `photo${String(++created).padStart(10, "0")}`, file: file.name }));
        if (attempts.length === 1) {
            return Response.json({ message: "Interrupted", detail: { completedFileCount: 1, uploadedAssets: saved } }, { status: 503 });
        }
        return Response.json(saved);
    };
    const picks = [first, first, anotherPick];
    await expect(assets_create(picks, target, request)).rejects.toMatchObject({ detail: { completedFileCount: 1 } });
    const rest = await assets_create(picks.slice(1), target, request);
    expect(attempts[1]).toEqual(attempts[0].slice(1));
    expect(rest.map(record => record.id)).toEqual(["photo0000000002", "photo0000000003"]);
    await assets_create([first], target, request);
    expect(attempts[0]).not.toContain(attempts[2][0]);
});

it("scopes a pending File's key to its attachment target and actor", async () => {
    const file = new File(["photo"], "photo.jpg");
    const keys: string[] = [];
    const request = async (_url: RequestInfo | URL, init?: RequestInit) => {
        keys.push((init!.body as FormData).get("uploadKeys") as string);
        return Response.json({ message: "Unavailable" }, { status: 503 });
    };
    for (const [target, actor] of [
        [{ waypoint: "first", trail: "trail" }, "a"],
        [{ waypoint: "second", trail: "trail" }, "a"],
        [{ waypoint: "first", trail: "trail" }, "b"],
        [{ waypoint: "first" }, "a"],
    ] as const) {
        await expect(assets_create([file], target, request, actor)).rejects.toMatchObject({ status: 503 });
    }
    expect(new Set(keys.slice(0, 3)).size).toBe(3);
    expect(keys[3]).toBe(keys[0]);
});

it.each([
    { name: "short", body: [asset] },
    { name: "long", body: [asset, asset, asset] },
    { name: "invalid record", body: [asset, null] },
])("retains pending keys after an invalid success receipt ($name)", async ({ body }) => {
    const files = [new File(["a"], "a.jpg"), new File(["b"], "b.jpg")];
    const target = { trail: "trail" };
    const attempts: FormDataEntryValue[][] = [];
    const committed = new Map<FormDataEntryValue, typeof asset>();
    const f = async (_url: RequestInfo | URL, init?: RequestInit) => {
        const keys = (init!.body as FormData).getAll("uploadKeys");
        attempts.push(keys);
        const saved = keys.map(key => {
            const record = committed.get(key) ?? { ...asset, id: `photo${String(committed.size + 1).padStart(10, "0")}` };
            committed.set(key, record);
            return record;
        });
        return Response.json(attempts.length === 1 ? body : saved);
    };
    await expect(assets_create(files, target, f)).rejects.toMatchObject({
        detail: { completedFileCount: 0, uploadedAssets: [] },
    });
    expect(committed.size).toBe(2);
    expect(await assets_create([...files], target, f)).toEqual([...committed.values()]);
    expect(attempts[1]).toEqual(attempts[0]);
    expect(committed.size).toBe(2);
});

it.each([
    { message: "upload_key_conflict" },
    { code: "upload_key_conflict", detail: { completedFileCount: 1, uploadedAssets: [] } },
    { code: "upload_key_conflict", detail: { completedFileCount: 1, uploadedAssets: [null] } },
])("does not guess a rejected batch item for an unrecognized or invalid conflict", async response => {
    const files = [new File(["a"], "a.jpg"), new File(["b"], "b.jpg")];
    const target = { trail: "trail" };
    const attempts: FormDataEntryValue[][] = [];
    const f = async (_url: RequestInfo | URL, init?: RequestInit) => {
        attempts.push((init!.body as FormData).getAll("uploadKeys"));
        return Response.json(response, { status: 409 });
    };
    for (let i = 0; i < 2; i++) {
        const failure = await assets_attach_to_target({ files: [...files], target, f }).catch(error => error);
        expect(failure.detail.completedAttachments).toEqual({ files: false, uploadedFiles: 0, assetIds: false });
    }
    expect(attempts[1]).toEqual(attempts[0]);
});

it("replaces a copied source identity before exposing linked photos", async () => {
    const linked = { ...asset, sourceAssetId: "source000000001" };
    const onLinked = vi.fn();
    const request = vi.fn(async () => Response.json([linked]));
    expect(await assets_attach_to_target({ assetIds: [linked.sourceAssetId], target: { trail: "trail" }, existingPhotos: [`/api/v1/assets/${linked.sourceAssetId}/file`], onLinked, f: request })).toEqual([photo]);
    expect(onLinked).toHaveBeenCalledWith([linked]);
});

it.each(["trail", "waypoint", "summit-log"] as const)("preserves existing photos when a %s edit omitted its photo list", async (kind) => {
    const { currentUser } = await import("./user_store");
    currentUser.set({ id: "user", actor: "actor", collectionId: "users", collectionName: "users", password: "unused" });
    const old = { id: "target000000001", name: "Trail", lat: 47, lon: 8, date: "2026-11-09", author: "actor", public: false, completed: true, like_count: 0, tags: [], photos: [photo], expand: { waypoints_via_trail: [], summit_logs_via_trail: [] } };
    const request = vi.fn(async (url: RequestInfo | URL, init?: RequestInit) => {
        if (String(url).includes("/federation/")) return Response.json({ status: "not_federated" });
        expect(init?.method).not.toBe("DELETE");
        return Response.json({ ...old, photos: undefined });
    });
    vi.stubGlobal("fetch", request);
    const pending = { ...old, name: "Edited", photos: undefined };
    try {
        if (kind === "trail") await (await import("./trail_store")).trails_update(old, pending);
        if (kind === "waypoint") await (await import("./waypoint_store")).waypoints_update({ ...old, expand: undefined }, { ...pending, expand: undefined });
        if (kind === "summit-log") await (await import("./summit_log_store")).summit_logs_update({ ...old, expand: undefined }, { ...pending, expand: undefined });
        expect(request.mock.calls.filter(([, init]) => init?.method === "DELETE")).toEqual([]);
    } finally { currentUser.set(null); }
});
