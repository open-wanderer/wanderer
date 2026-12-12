import { flushSync, mount, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import JSZip from "jszip";
import UrlImportModal from "#lib/components/settings/url_import_modal.svelte";
import GPX from "#lib/models/gpx/gpx.ts";
import * as fileUtils from "#lib/util/file_util.ts";
import messages from "#lib/i18n/locales/en.json";
import Page from "./+page.svelte";
import { backgroundTaskStore } from "#lib/stores/background_task_store.svelte.ts";
import { uploadStore } from "#lib/stores/upload_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";

vi.mock("$app/env/public", () => ({ PUBLIC_POCKETBASE_URL: "https://a.example", PUBLIC_MAP_MAX_POLYLINES: undefined, PUBLIC_PRIVATE_INSTANCE: undefined }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/theme_store.ts", async () => { const { writable } = await import("svelte/store"); return { theme: writable("light") }; });

const { showModal, close } = HTMLDialogElement.prototype;
beforeEach(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
    HTMLDialogElement.prototype.showModal = function () { this.open = true; };
    HTMLDialogElement.prototype.close = function () { this.open = false; };
    vi.spyOn(window, "scrollTo").mockImplementation(() => {});
});

afterEach(() => {
    HTMLDialogElement.prototype.showModal = showModal;
    HTMLDialogElement.prototype.close = close;
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    uploadStore.enqueuedUploads = [];
    uploadStore.completedUploads = [];
    uploadStore.uploading = false;
    backgroundTaskStore.tasks = [];
    document.body.replaceChildren();
});

function captureUploads() {
    const sent: { xhr: XMLHttpRequest; form: FormData }[] = [];
    vi.spyOn(XMLHttpRequest.prototype, "send").mockImplementation(function (this: XMLHttpRequest, body) {
        sent.push({ xhr: this, form: body as FormData });
    });
    return sent;
}

function reply(xhr: XMLHttpRequest, status: number, payload: object) {
    vi.spyOn(xhr, "status", "get").mockReturnValue(status);
    vi.spyOn(xhr, "responseText", "get").mockReturnValue(JSON.stringify(payload));
    xhr.dispatchEvent(new Event("load"));
}

it("leaves difficulty to the upload endpoint for all files, including retries and duplicate overrides", async () => {
    const sent = captureUploads();
    const target = document.body.appendChild(document.createElement("div"));
    const component = mount(Page, { target });
    try {
        flushSync();
        const input = target.querySelector("#file-input")!;
        Object.defineProperty(input, "files", {
            value: ["first.gpx", "second.gpx"].map(name => new File(["<gpx/>"], name)),
        });
        input.dispatchEvent(new Event("change", { bubbles: true }));
        expect(sent).toHaveLength(2);

        sent[0].xhr.upload.dispatchEvent(new ProgressEvent("progress", { lengthComputable: true, loaded: 1, total: 4 }));
        expect(uploadStore.enqueuedUploads[0].progress).toBe(25);
        reply(sent[0].xhr, 503, { message: "Try again" });
        reply(sent[1].xhr, 200, { id: "second" });

        const firstTask = () => backgroundTaskStore.tasks.find(task => task.title === "first.gpx");
        await vi.waitFor(() => expect(firstTask()?.actions?.[0]?.label).toBe(messages["upload-retry"]));
        await firstTask()?.actions?.[0].run?.();
        expect(sent).toHaveLength(3);
        reply(sent[2].xhr, 400, { message: "Duplicate trail", id: "existing", domain: "tester", name: "Existing trail" });

        await vi.waitFor(() => expect(firstTask()?.actions?.[0]?.label).toBe(messages["upload-force"]));
        await firstTask()?.actions?.[0].run?.();
        expect(sent).toHaveLength(4);
        reply(sent[3].xhr, 200, { id: "first" });
        await vi.waitFor(() => expect(firstTask()?.status).toBe("success"));

        expect(sent.map(({ form }) => [form.get("name"), form.get("difficulty"), form.get("ignoreDuplicates")])).toEqual([
            ["first.gpx", null, "false"],
            ["second.gpx", null, "false"],
            ["first.gpx", null, "false"],
            ["first.gpx", null, "true"],
        ]);
    } finally {
        await unmount(component);
    }
});

it("omits difficulty from uploads started in the URL import modal", async () => {
    const sent = captureUploads();
    vi.stubGlobal("fetch", vi.fn(async () => new Response("<gpx/>")));
    const target = document.body.appendChild(document.createElement("div"));
    const component = mount(UrlImportModal, { target });
    try {
        flushSync();
        component.openModal();
        const form = target.querySelector<HTMLFormElement>("#url-import-form")!;
        const url = form.querySelector<HTMLInputElement>('input[name="url"]')!;
        url.value = "https://example.com/download.gpx";
        url.dispatchEvent(new Event("input", { bubbles: true }));
        form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }));

        await vi.waitFor(() => expect(sent).toHaveLength(1));
        expect(sent[0].form.get("name")).toBe("download.gpx");
        expect(sent[0].form.has("difficulty")).toBe(false);
        reply(sent[0].xhr, 200, { id: "download" });
        await vi.waitFor(() => expect(target.querySelector("dialog")?.open).toBe(false));
    } finally {
        await unmount(component);
    }
});

it("exports owned account trails and metadata even when an earlier trail has no GPX file", async () => {
    currentUser.set({ id: "owner", actor: "author" } as never);
    const downloaded = vi.spyOn(fileUtils, "saveAs").mockImplementation(() => {});
    const request = vi.fn(async (input: RequestInfo | URL) => {
        const url = new URL(String(input), "http://localhost");
        if (url.pathname === "/api/v1/trail") {
            expect(url.searchParams.get("perPage")).toBe("100");
            expect(url.searchParams.get("filter")).toBe('author = "author"');
            expect(url.searchParams.get("photos")).toBe("false");
            expect(url.searchParams.get("expand")).not.toContain("_assets_");
            expect(url.searchParams.get("expand")?.split(",")).toContain("author");
            return Response.json({ items: [
                { id: "trail0000000001", collectionId: "trails", name: "Photo hike", gpx: "", author: "author", expand: { author: { preferred_username: "alice" }, waypoints_via_trail: [{ name: "Summit", lat: 47, lon: 8 }], summit_logs_via_trail: [] } },
                { id: "trail0000000002", collectionId: "trails", name: "Tracked hike", gpx: "track.gpx", author: "author", expand: { author: { preferred_username: "alice" }, waypoints_via_trail: [], summit_logs_via_trail: [] } },
            ] });
        }
        if (url.pathname === "/api/v1/files/trails/trail0000000002/track.gpx") return new Response('<gpx version="1.1" creator="test"><trk><trkseg><trkpt lat="46" lon="7"/></trkseg></trk></gpx>');
        throw new Error(`Unexpected export request ${url}`);
    });
    vi.stubGlobal("fetch", request);
    const target = document.createElement("div");
    document.body.append(target);
    const component = mount(Page, { target });
    try {
        flushSync();
        const open = [...target.querySelectorAll<HTMLButtonElement>("button")].find((button) => button.textContent?.trim() === messages["export-all-trails"]);
        expect(open).toBeDefined();
        open!.click();
        flushSync();
        const save = target.querySelector<HTMLButtonElement>('button[name="save"]')!;
        save.click();
        await vi.waitFor(() => expect(downloaded).toHaveBeenCalledOnce());
        const blob = downloaded.mock.calls[0][0];
        const bytes = await new Promise<ArrayBuffer>((resolve, reject) => { const reader = new FileReader(); reader.onload = () => resolve(reader.result as ArrayBuffer); reader.onerror = reject; reader.readAsArrayBuffer(blob); });
        const zip = await JSZip.loadAsync(bytes);
        const photoPath = "Photo hike [trail0000000001]/Photo hike.gpx";
        const trackedPath = "Tracked hike [trail0000000002]/Tracked hike.gpx";
        expect(Object.keys(zip.files).filter((name) => !zip.files[name].dir)).toEqual([photoPath, trackedPath]);
        const photoHike = GPX.parse(await zip.file(photoPath)!.async("string"));
        expect(photoHike).not.toBeInstanceOf(Error);
        expect((photoHike as GPX).metadata?.name).toBe("Photo hike");
        expect((photoHike as GPX).wpt?.[0].name).toBe("Summit");
        const tracked = GPX.parse(await zip.file(trackedPath)!.async("string"));
        expect((tracked as GPX).trk?.[0].trkseg?.[0].trkpt?.[0].$.lat).toBe(46);
    } finally {
        await unmount(component);
    }
});
