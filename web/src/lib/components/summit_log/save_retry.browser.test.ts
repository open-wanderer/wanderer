import { aID, assetsPath, deferred, formPath, panel, savedEntry, unavailable } from "./save_test_fixture.ts";
import { flushSync, tick } from "svelte";
import { expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { asset_photo_url } from "#lib/stores/asset_store.ts";
import * as uploads from "#lib/util/asset_upload_util.ts";

const updatePath = `${formPath}/${aID}`;
const resourcePath = `/api/v1/summit-log/${aID}`;
const picked = (name: string) => new File([name], name, { type: "image/jpeg" });
const asset = (n: number, file: string) => ({
    id: `asset${String(n).padStart(10, "0")}`, type: "photo" as const, collectionId: "assets", file,
});
const photoURL = (record: ReturnType<typeof asset>) => asset_photo_url(record as Parameters<typeof asset_photo_url>[0]);

it("replays a committed photo after the summit-book form loses the upload reply", async () => {
    const selected = picked("outing.jpg");
    const receipts = new Map<string, ReturnType<typeof asset>>();
    const keys: string[] = [];
    const entry = () => savedEntry(aID, "Saved entry", [...receipts.values()].map(photoURL));
    const ui = await panel({ completed: true, wire: (path, init) => {
        if (path === formPath || path === updatePath) return Response.json(entry());
        expect(path).toBe(assetsPath);
        const form = init.body as FormData;
        expect(form.get("summit_log")).toBe(aID);
        expect(form.get("files")).toBe(selected);
        const key = String(form.get("uploadKeys"));
        keys.push(key);
        if (!receipts.has(key)) {
            receipts.set(key, asset(receipts.size + 1, selected.name));
            throw new TypeError("Reply lost after commit");
        }
        return Response.json([receipts.get(key)]);
    } });
    await ui.add();
    ui.pick(selected);
    await vi.waitFor(() => expect(ui.photoCards()).toHaveLength(1));
    ui.save().click();
    await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledOnce());
    await vi.waitFor(() => expect(ui.save().disabled).toBe(false));
    expect(ui.modal.open).toBe(true);
    expect(ui.photoCards()).toHaveLength(1);
    expect(ui.rows()).toHaveLength(1);
    ui.save().click();
    await vi.waitFor(() => expect(ui.modal.open).toBe(false));
    expect(keys[0]).toMatch(/^[0-9a-f]{32}$/);
    expect(keys).toEqual([keys[0], keys[0]]);
    expect(receipts.size).toBe(1);
    expect(ui.rows()).toHaveLength(1);
    await ui.edit("Saved entry");
    expect(ui.photoCards()).toHaveLength(1);
    expect(ui.requests.mock.calls.map(([path, init]) => `${init.method} ${path}`))
        .toEqual([`PUT ${formPath}`, `PUT ${assetsPath}`, `POST ${updatePath}`, `PUT ${assetsPath}`]);
});

it.each(["create", "update"] as const)("keeps completed photo batches through two %s summit-book saves", async mode => {
    const files = Array.from({ length: 16 }, (_, index) => {
        const file = picked(`photo${index}.jpg`);
        // Exercise production batch boundaries without allocating 320 MB.
        Object.defineProperty(file, "size", { value: 20 * 1024 * 1024 });
        return file;
    });
    const uploaded: ReturnType<typeof asset>[] = [];
    const batches: { files: File[], keys: FormDataEntryValue[] }[] = [];
    const entry = () => savedEntry(aID, "Saved entry", uploaded.map(photoURL));
    const ui = await panel({ entries: mode === "update" ? [entry()] : [], completed: true, wire: (path, init) => {
        if (path === formPath || path === updatePath) return Response.json(entry());
        expect(path).toBe(assetsPath);
        const form = init.body as FormData;
        expect(form.get("summit_log")).toBe(aID);
        const selected = form.getAll("files") as File[];
        batches.push({ files: selected, keys: form.getAll("uploadKeys") });
        const failing = batches.length === 2;
        const records = (failing ? selected.slice(0, 2) : selected)
            .map(file => asset(files.indexOf(file), file.name));
        uploaded.push(...records);
        return failing ? Response.json({ message: "Photo save interrupted", detail: {
            uploadedAssets: records, attachedAssets: records, completedFileCount: records.length,
        } }, { status: 503 }) : Response.json(records);
    } });
    if (mode === "update") await ui.edit("Saved entry");
    else await ui.add();
    const uploadIdentities = () => ui.photoCards().length;
    ui.pick(...files);
    await vi.waitFor(() => expect(uploadIdentities()).toBe(16));
    ui.save().click();
    await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledOnce());
    await vi.waitFor(() => expect(ui.save().disabled).toBe(false));
    expect(ui.modal.open).toBe(true);
    expect(ui.rows()).toHaveLength(1);
    expect(uploaded).toHaveLength(14);
    expect(uploadIdentities()).toBe(16); // 14 saved plus the exact two pending Files
    ui.save().click();
    await vi.waitFor(() => expect(ui.modal.open).toBe(false));
    const expected = [files.slice(0, 12), files.slice(12), files.slice(14)];
    expect(batches.map(batch => batch.files.map(file => file.name))).toEqual(expected.map(batch => batch.map(file => file.name)));
    for (const [i, batch] of batches.entries()) {
        batch.files.forEach((file, index) => expect(file).toBe(expected[i][index]));
    }
    expect(batches[2].keys).toEqual(batches[1].keys.slice(2));
    expect(uploaded.map(record => record.file)).toEqual(files.map(file => file.name));
    expect(ui.requests.mock.calls.filter(([path]) => path === formPath)).toHaveLength(mode === "create" ? 1 : 0);
    expect(ui.requests.mock.calls.filter(([path]) => path === updatePath)).toHaveLength(mode === "create" ? 1 : 2);
    expect(ui.requests.mock.calls.filter(([, init]) => init.method === "DELETE")).toEqual([]);
    await ui.edit("Saved entry");
    expect(ui.photoCards()).toHaveLength(16);
});

it.each([
    ["success", "success", "summit-log-saved-after-close"],
    ["error", "error", "error-saving-summit-log"],
    ["partial", "error", "summit-log-save-partial"],
    ["committed metadata", "error", "summit-log-save-partial"],
    ["conflict", "error", "summit-log-save-photo-conflict"],
] as const)("reports a settled %s globally after the summit dialog closes", async (outcome, type, key) => {
    const held = deferred<Response>();
    const entry = savedEntry(aID, "Previous entry");
    const withPhoto = outcome === "partial" || outcome === "conflict";
    const ui = await panel({ wire: path => {
        if (path === formPath) return withPhoto ? Response.json(entry) : held.result;
        expect(path).toBe(assetsPath);
        return held.result;
    } });
    await ui.add();
    if (withPhoto) {
        ui.pick(picked("photo.jpg"));
        await vi.waitFor(() => expect(ui.photoCards()).toHaveLength(1));
    }
    ui.save().click();
    await vi.waitFor(() => expect(ui.requests).toHaveBeenCalledTimes(withPhoto ? 2 : 1));
    expect(ui.notify).not.toHaveBeenCalled();
    ui.dismiss();
    await ui.add();
    const other = picked("another.jpg");
    ui.pick(other);
    await vi.waitFor(() => expect(ui.photoCards()).toHaveLength(1));
    const byOutcome = {
        success: () => Response.json(entry),
        error: unavailable,
        partial: unavailable,
        "committed metadata": () => Response.json({ detail: { recordCommitted: true, savedRecord: entry } }, { status: 500 }),
        conflict: () => Response.json({ code: "upload_key_conflict" }, { status: 409 }),
    };
    held.finish(byOutcome[outcome]());
    await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ type, text: messages[key] })));
    expect(ui.promptCount()).toBe(0);
    expect(ui.modal.open).toBe(true);
    expect(ui.save().disabled).toBe(false);
    expect(ui.modal.querySelector("h3")?.textContent).toBe(messages["add-entry"]);
    expect(ui.photoCards()).toHaveLength(1);
});

it("sends no write or save feedback for an abandoned pre-write draft", async () => {
    const pending = picked("waiting.jpg");
    const prep = deferred<File>();
    const convert = vi.spyOn(uploads, "convertAssetUploadFile").mockReturnValueOnce(prep.result);
    const ui = await panel({ wire: () => { throw new Error("No write expected"); } });
    await ui.add();
    ui.pick(pending);
    await vi.waitFor(() => expect(convert).toHaveBeenCalledWith(pending));
    ui.save().click();
    flushSync();
    expect(ui.save().disabled).toBe(true);
    ui.dismiss();
    prep.finish(pending);
    await new Promise(resolve => setTimeout(resolve, 0));
    expect(ui.requests).not.toHaveBeenCalled();
    expect(ui.notify).not.toHaveBeenCalled();
    expect(ui.promptCount()).toBe(0);
});

it("allows removing this session's acknowledged photo on retry without deleting an unseen photo", async () => {
    const first = picked("already-committed.jpg");
    const rejected = picked("terminal-conflict.jpg");
    const pending = picked("still-pending.jpg");
    const firstAsset = asset(1, first.name);
    const unseen = asset(2, "unseen.jpg");
    const lastAsset = asset(3, pending.name);
    const linked: ReturnType<typeof asset>[] = [];
    const entry = () => savedEntry(aID, "Saved entry", linked.map(photoURL));
    const keys: FormDataEntryValue[][] = [];
    let created = false;
    const ui = await panel({ entries: () => created ? [entry()] : [], wire: (path, init) => {
        if (path === formPath || path === updatePath) {
            created = true;
            return Response.json(entry());
        }
        if (path === `${assetsPath}/${firstAsset.id}` && init.method === "DELETE") {
            linked.splice(linked.indexOf(firstAsset), 1);
            return Response.json({});
        }
        expect(path).toBe(assetsPath);
        const attachment = init.body as FormData;
        keys.push(attachment.getAll("uploadKeys"));
        const actual = attachment.getAll("files");
        if (keys.length === 1) {
            expect(actual).toEqual([first, rejected, pending]);
            linked.push(firstAsset);
            return Response.json({
                code: "upload_key_conflict",
                detail: { uploadedAssets: [firstAsset], attachedAssets: [firstAsset], completedFileCount: 1 },
            }, { status: 409 });
        }
        expect(actual).toHaveLength(1);
        expect(actual[0]).toBe(pending);
        linked.push(lastAsset);
        return Response.json([lastAsset]);
    } });
    await ui.add();
    ui.pick(first, rejected, pending);
    await vi.waitFor(() => expect(ui.photoCards()).toHaveLength(3));
    ui.save().click();
    await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({
        text: messages["summit-log-save-photo-conflict"],
    })));
    await vi.waitFor(() => expect(ui.save().disabled).toBe(false));
    expect(ui.photoCards()).toHaveLength(2);
    const removeFirst = Array.from(ui.photoCards()).find(btn => btn.closest("[style]")?.getAttribute("style")?.includes(firstAsset.id));
    expect(removeFirst).toBeDefined();
    removeFirst!.click();
    await tick();
    expect(ui.photoCards()).toHaveLength(1);
    expect(ui.promptCount()).toBe(0);

    linked.push(unseen);
    await ui.refetch();
    expect(ui.photoCards()).toHaveLength(1);
    ui.save().click();
    await vi.waitFor(() => expect(ui.modal.open).toBe(false));
    expect(keys[1]).toEqual(keys[0].slice(2));
    expect(linked).toEqual([unseen, lastAsset]);
    expect(ui.requests.mock.calls.map(([path]) => path)).toEqual([
        formPath, assetsPath, updatePath, assetsPath, `${assetsPath}/${firstAsset.id}`,
    ]);
    expect(ui.promptCount()).toBe(1);
    ui.declineCompletion();
    await ui.edit("Saved entry");
    expect(ui.photoCards()).toHaveLength(2);
});

it("admits a refetched create before its reply and keeps the original that was never shown in the new draft", async () => {
    const metadata = deferred<Response>(), receipt = deferred<Response>();
    const file = picked("first-photo.jpg");
    const original = photoURL(asset(1, file.name));
    let persisted = savedEntry(aID, "Earlier create");
    let listed = false;
    const ui = await panel({ entries: () => listed ? [persisted] : [], completed: true, wire: (path, init) => {
        if (path === formPath) return metadata.result;
        if (path === resourcePath) return Response.json(persisted);
        if (path === assetsPath) return receipt.result;
        expect(path).toBe(updatePath);
        persisted = { ...persisted, text: (init.body as FormData).get("text") as string };
        return Response.json(persisted);
    } });
    await ui.add();
    ui.pick(file, picked("must-fail.jpg"));
    await vi.waitFor(() => expect(ui.photoCards()).toHaveLength(2));
    ui.save().click();
    await vi.waitFor(() => expect(ui.requests).toHaveBeenCalledOnce());
    ui.dismiss();
    listed = true;
    await ui.refetch();
    await ui.edit("Earlier create");
    expect(ui.photoCards()).toHaveLength(0);
    metadata.finish(Response.json(persisted));
    await vi.waitFor(() => expect(ui.requests).toHaveBeenCalledTimes(2));
    persisted = { ...persisted, photos: [original] };
    receipt.finish(Response.json({
        message: "Later upload failed", detail: { uploadedAssets: [asset(1, file.name)], completedFileCount: 1 },
    }, { status: 400 }));
    await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledWith(expect.objectContaining({ text: messages["summit-log-save-partial"] })));
    expect(ui.photoCards()).toHaveLength(0);
    ui.save().click();
    await vi.waitFor(() => expect(ui.modal.open).toBe(false));
    expect(ui.rows()).toHaveLength(1);
    expect(ui.requests.mock.calls.map(([path]) => path)).toEqual([formPath, assetsPath, resourcePath, updatePath]);
    await ui.edit("Earlier create");
    expect(ui.photoCards()).toHaveLength(1);
});

it("does not treat a photo omitted by a partial response as a user removal on retry", async () => {
    const original = asset(1, "original.jpg");
    const selected = picked("new.jpg");
    const added = asset(2, selected.name);
    const opened = savedEntry(aID, "Existing entry", [photoURL(original)]);
    let uploads = 0;
    const ui = await panel({ entries: [opened], completed: true, wire: (path, request) => {
        if (path === updatePath) return Response.json(uploads ? opened : { ...opened, photos: [] });
        expect(path).toBe(assetsPath);
        expect((request.body as FormData).get("files")).toBe(selected);
        return ++uploads === 1 ? unavailable() : Response.json([added]);
    } });
    await ui.edit("Existing entry");
    expect(ui.photoCards()).toHaveLength(1);
    ui.pick(selected);
    await vi.waitFor(() => expect(ui.photoCards()).toHaveLength(2));
    ui.save().click();
    await vi.waitFor(() => expect(ui.notify).toHaveBeenCalledOnce());
    await vi.waitFor(() => expect(ui.save().disabled).toBe(false));
    expect(ui.photoCards()).toHaveLength(1);
    ui.save().click();
    await vi.waitFor(() => expect(ui.modal.open).toBe(false));
    expect(ui.requests.mock.calls.map(([path]) => path)).toEqual([updatePath, assetsPath, updatePath, assetsPath]);
    await ui.edit("Existing entry");
    expect(ui.photoCards()).toHaveLength(2);
});
