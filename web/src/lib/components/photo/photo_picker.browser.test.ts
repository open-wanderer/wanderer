import { flushSync, mount, tick, unmount } from "svelte";
import { fromStore, get, writable } from "svelte/store";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { Trail } from "#lib/models/trail.ts";
import * as uploads from "#lib/util/asset_upload_util.ts";
import * as files from "#lib/util/file_util.ts";
import Harness, { type PhotoPickerFormApi } from "./photo_picker_form_harness.svelte";
import PhotoPicker from "./photo_picker.svelte";

vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "https://a.example",
    PUBLIC_MAP_MAX_POLYLINES: undefined,
    PUBLIC_PRIVATE_INSTANCE: undefined,
}));

const first = "first.jpg";
const second = "second.jpg";
const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", { "delete": "Delete", "make-thumbnail": "Make thumbnail", "photo-conversion-failed": "Could not prepare {file}" });
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.restoreAllMocks();
    vi.useRealTimers();
});

function mountForm() {
    const saved = new Trail("Saved", { id: "trail0000000001", photos: [first, second] });
    const api = {} as PhotoPickerFormApi;
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(Harness, { target, props: { api, saved } }));
    flushSync();
    api.save();
    flushSync();
    return { api, saved, target };
}

async function removePhoto(target: HTMLElement, index: number) {
    (target.querySelectorAll('button[aria-label="Delete photo"]')[index] as HTMLButtonElement).click();
    flushSync();
    await tick();
}

function mountUploads(picked: File[], trailEditor = false) {
    const formData = writable({ photos: [] as string[], _photos: picked });
    const values = fromStore(formData);
    const target = document.createElement("div");
    document.body.append(target);
    const picker = mount(PhotoPicker, { target, props: {
        id: "uploads",
        trailEditor,
        get parent() { return values.current; },
        get photos() { return values.current.photos; },
        set photos(photos) { formData.update((value) => ({ ...value, photos })); },
        get photoFiles() { return values.current._photos; },
        set photoFiles(_photos) { formData.update((value) => ({ ...value, _photos: _photos ?? [] })); },
    } });
    mounted.push(picker);
    flushSync();
    return {
        target,
        picker,
        uploads: () => get(formData)._photos,
        replace(next: File[]) {
            formData.update((value) => ({ ...value, _photos: next }));
            flushSync();
        },
    };
}

function selectFiles(target: HTMLElement, ...files: File[]) {
    const input = target.querySelector<HTMLInputElement>("input[type=file]")!;
    Object.defineProperty(input, "files", { configurable: true, value: files });
    input.dispatchEvent(new Event("change", { bubbles: true }));
    flushSync();
}

describe("PhotoPicker trail save lock", () => {
    it("waits for overlapping picks and prevents changes through the DOM until unlocked", async () => {
        const form = mountUploads([], true);
        const first = new File(["first"], "first.jpg", { type: "image/jpeg" });
        const second = new File(["second"], "second.jpg", { type: "image/jpeg" });
        const ignored = new File(["ignored"], "ignored.jpg", { type: "image/jpeg" });
        const finish = new Map<File, () => void>();
        const convert = vi.spyOn(uploads, "convertAssetUploadFile").mockImplementation(file =>
            new Promise(resolve => finish.set(file, () => resolve(file))),
        );
        selectFiles(form.target, first);
        selectFiles(form.target, second);
        await vi.waitFor(() => expect(convert).toHaveBeenCalledTimes(2));

        const ready = vi.fn();
        const waiting = form.picker.beginSave().then(ready);
        flushSync();
        expect(form.target.querySelector('[aria-label="Open photo browser"]')?.matches(":disabled")).toBe(true);
        selectFiles(form.target, ignored);
        finish.get(first)!();
        await vi.waitFor(() => expect(form.target.querySelector('[aria-label="Delete photo"]')?.matches(":disabled")).toBe(true));
        form.target.querySelector('[aria-label="Delete photo"]')!.dispatchEvent(new MouseEvent("click", { bubbles: true }));
        expect(ready).not.toHaveBeenCalled();
        expect(form.uploads()[0]).toBe(first);

        finish.get(second)!();
        await waiting;
        expect(ready).toHaveBeenCalledWith([]);
        expect(form.uploads()).toHaveLength(2);
        expect(form.uploads()[0]).toBe(first);
        expect(form.uploads()[1]).toBe(second);
        expect(convert).toHaveBeenCalledTimes(2);
        form.picker.endSave();
        flushSync();
        expect(form.target.querySelector('[aria-label="Open photo browser"]')?.matches(":disabled")).toBe(false);
    });

    it("reports a completed preparation failure once and keeps the good File for a retry", async () => {
        const form = mountUploads([], true);
        const good = new File(["good"], "good.jpg", { type: "image/jpeg" });
        const broken = new File(["broken"], "broken.heic", { type: "image/heic" });
        const convert = vi.spyOn(uploads, "convertAssetUploadFile")
            .mockRejectedValueOnce(new Error("Invalid image"))
            .mockResolvedValueOnce(good);
        selectFiles(form.target, broken, good);
        await vi.waitFor(() => expect(form.uploads()).toHaveLength(1));
        expect(await form.picker.beginSave()).toEqual([broken.name]);
        form.picker.endSave();
        expect(await form.picker.beginSave()).toEqual([]);
        expect(form.uploads()[0]).toBe(good);
        expect(convert).toHaveBeenCalledTimes(2);
        form.picker.endSave();
    });

    it("bounds each trail preparation and discards late resolution without discarding siblings", async () => {
        vi.useFakeTimers();
        const form = mountUploads([], true);
        const stalled = new File(["stalled"], "stalled.heic", { type: "image/heic" });
        const converted = new File(["late photo"], "stalled.jpg", { type: "image/jpeg" });
        const good = new File(["good"], "good.jpg", { type: "image/jpeg" });
        let release: (file: File) => void;
        const convert = vi.spyOn(uploads, "convertAssetUploadFile")
            .mockImplementationOnce(() => new Promise(resolve => { release = resolve; }))
            .mockResolvedValueOnce(good);
        selectFiles(form.target, stalled, good);

        const pendingSave = form.picker.beginSave();
        await vi.waitFor(() => expect(convert).toHaveBeenCalledWith(stalled));
        await vi.advanceTimersByTimeAsync(30_000);
        expect(await pendingSave).toEqual([stalled.name]);
        expect(form.uploads()).toEqual([good]);
        form.picker.endSave();
        release!(converted);
        await vi.advanceTimersByTimeAsync(0);
        expect(form.uploads()).toEqual([good]);
        expect(form.uploads()[0]).toBe(good);
    });

    it("coalesces failed names without letting a replacement hide a newer failure during Save", async () => {
        const form = mountUploads([], true);
        const broken = new File(["bad"], "retake.heic", { type: "image/heic" });
        const replacement = new File(["new"], "retake.jpg", { type: "image/jpeg" });
        const firstGood = new File(["good"], "first.jpg", { type: "image/jpeg" });
        const nextGood = new File(["good"], "next.jpg", { type: "image/jpeg" });
        let finishReplacement: (file: File) => void;
        let failDuringSave: (e: Error) => void;
        vi.spyOn(uploads, "convertAssetUploadFile")
            .mockRejectedValueOnce(new Error("Previous failed pick"))
            .mockResolvedValueOnce(firstGood)
            .mockImplementationOnce(() => new Promise(resolve => { finishReplacement = resolve; }))
            .mockImplementationOnce(() => new Promise((_, reject) => { failDuringSave = reject; }))
            .mockResolvedValueOnce(nextGood);
        selectFiles(form.target, broken, firstGood);
        await vi.waitFor(() => expect(form.uploads()).toEqual([firstGood]));
        selectFiles(form.target, replacement);
        await vi.waitFor(() => expect(finishReplacement).toBeTypeOf("function"));
        selectFiles(form.target, broken, nextGood);
        await vi.waitFor(() => expect(failDuringSave).toBeTypeOf("function"));

        const pendingSave = form.picker.beginSave();
        failDuringSave!(new Error("Now failed during Save"));
        await vi.waitFor(() => expect(form.uploads()).toEqual([firstGood, nextGood]));
        finishReplacement!(replacement);
        expect(await pendingSave).toEqual([broken.name]);
        expect(form.uploads()).toEqual([firstGood, nextGood, replacement]);
        form.picker.endSave();
    });

    it("does not apply the trail deadline to modal photo processing", async () => {
        vi.useFakeTimers();
        const form = mountUploads([]);
        const picked = new File(["selected"], "modal.heic", { type: "image/heic" });
        const converted = new File(["converted"], "modal.jpg", { type: "image/jpeg" });
        let release: (file: File) => void;
        const convert = vi.spyOn(uploads, "convertAssetUploadFile")
            .mockImplementationOnce(() => new Promise(resolve => { release = resolve; }));
        selectFiles(form.target, picked);
        await vi.waitFor(() => expect(convert).toHaveBeenCalledWith(picked));
        await vi.advanceTimersByTimeAsync(35_000);
        release!(converted);
        await vi.waitFor(() => expect(form.uploads()[0]).toBe(converted));
    });
});

function controlledPreviews() {
    const pending: { file: File; resolve: (value: string) => void }[] = [];
    const reader = vi.spyOn(files, "readAsDataURLAsync").mockImplementation((file) =>
        new Promise<string>((resolve) => pending.push({ file, resolve })),
    );
    return {
        reader,
        takeReads: () => pending.splice(0),
        async finish(reads: typeof pending) {
            for (const { file, resolve } of reads) resolve(`data:image/jpeg;base64,${file.name}`);
            await new Promise((resolve) => setTimeout(resolve, 0));
            flushSync();
            await tick();
        },
    };
}

describe("PhotoPicker photo removal", () => {
    it("preserves the stored baseline when felte shares the saved photo array", async () => {
        const { api, saved, target } = mountForm();
        expect(api.formPhotos()).toBe(saved.photos);

        await removePhoto(target, 0);

        expect(api.formPhotos()).toEqual([second]);
        expect(api.storedPhotos()).toEqual([first, second]);
    });

    it("removes an upload without mutating a plain caller-owned file array", async () => {
        const files = [new File(["first"], "first.jpg"), new File(["second"], "second.jpg")];
        const target = document.createElement("div");
        document.body.append(target);
        mounted.push(mount(PhotoPicker, { target, props: { id: "plain", parent: {}, photos: [], photoFiles: files } }));
        flushSync();
        await vi.waitFor(() => expect(target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(2));

        await removePhoto(target, 0);

        expect(files).toHaveLength(2);
        expect(files.map((file) => file.name)).toEqual(["first.jpg", "second.jpg"]);
        await vi.waitFor(() => expect(target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(1));
    });

    it("keeps a store-bound picker empty when an older upload read finishes after both deletes", async () => {
        const previews = controlledPreviews();
        const uploads = [new File(["first"], "first.jpg"), new File(["second"], "second.jpg")];
        const form = mountUploads(uploads);
        await previews.finish(previews.takeReads());
        expect(form.target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(2);

        await removePhoto(form.target, 0);
        const olderReads = previews.takeReads();
        await removePhoto(form.target, 0);
        await previews.finish(previews.takeReads());
        await previews.finish(olderReads);

        expect(form.uploads()).toEqual([]);
        expect(form.target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(0);
        expect(previews.reader).toHaveBeenCalledTimes(2);
    });

    it("keeps the remaining store-bound upload aligned when older reads finish last", async () => {
        const previews = controlledPreviews();
        const uploads = [new File(["first"], "first.jpg"), new File(["second"], "second.jpg"), new File(["third"], "third.jpg")];
        const form = mountUploads(uploads);
        await previews.finish(previews.takeReads());
        expect(form.target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(3);

        await removePhoto(form.target, 0);
        const olderReads = previews.takeReads();
        await removePhoto(form.target, 0);
        await previews.finish(previews.takeReads());
        await previews.finish(olderReads);

        expect(form.uploads()).toEqual([uploads[2]]);
        expect(form.target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(1);
        expect(form.target.querySelector('[style*="background-image"]')?.getAttribute("style")).toContain("third.jpg");
        await removePhoto(form.target, 0);
        expect(form.uploads()).toEqual([]);
        expect(previews.reader).toHaveBeenCalledTimes(3);
    });

    it("ignores an earlier upload preview after the store replaces the selection", async () => {
        const previews = controlledPreviews();
        const oldUpload = new File(["old"], "old.jpg");
        const newUpload = new File(["new"], "new.jpg");
        const form = mountUploads([oldUpload]);
        const olderReads = previews.takeReads();

        form.replace([newUpload]);
        await previews.finish(previews.takeReads());
        await previews.finish(olderReads);

        expect(previews.reader.mock.calls.map(([file]) => file)).toEqual([oldUpload, newUpload]);
        expect(form.uploads()).toEqual([newUpload]);
        expect(form.target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(1);
        expect(form.target.querySelector('[style*="background-image"]')?.getAttribute("style")).toContain("new.jpg");
    });
});

it("deletes a pending photo when saved photos were omitted", async () => {
    const target = document.createElement("div");
    document.body.append(target);
    const photoFile = new File(["photo"], "pending.jpg", { type: "image/jpeg" });
    vi.spyOn(files, "readAsDataURLAsync").mockResolvedValue("data:image/jpeg;base64,cGhvdG8=");
    mounted.push(mount(PhotoPicker, { target, props: { id: "optional", parent: {}, photos: undefined, photoFiles: [photoFile] } }));
    await tick();
    flushSync();
    await tick();
    await vi.waitFor(() => expect(target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(1));
    await removePhoto(target, 0);
    expect(target.querySelectorAll('button[aria-label="Delete photo"]')).toHaveLength(0);
});
