import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { SummitLog } from "#lib/models/summit_log.ts";
import { Waypoint } from "#lib/models/waypoint.ts";
import { summitLog } from "#lib/stores/summit_log_store.ts";
import * as toast from "#lib/stores/toast_store.svelte.ts";
import { waypoint } from "#lib/stores/waypoint_store.ts";
import * as uploads from "#lib/util/asset_upload_util.ts";
import * as exif from "#lib/util/exif_util.ts";
import * as files from "#lib/util/file_util.ts";
import SummitLogModal from "../summit_log/summit_log_modal.svelte";
import WaypointModal from "../waypoint/waypoint_modal.svelte";

vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "http://127.0.0.1:8090",
    PUBLIC_MAP_MAX_POLYLINES: undefined,
    PUBLIC_PRIVATE_INSTANCE: undefined,
}));
vi.mock("../trail/trail_picker.svelte", () => ({ default: () => {} }));

type Kind = "waypoint" | "summit log";
type Draft = Waypoint | SummitLog;
type Save = (draft: Draft) => boolean | void | Promise<boolean>;
const mounted: ReturnType<typeof mount>[] = [];
const dialogs = HTMLDialogElement.prototype;
const { showModal, close } = dialogs;
const nativeCloseEvents: (() => void)[] = [];
const firstId = "first0000000001";
const nextId = "next00000000001";

beforeAll(() => {
    addMessages("en", messages);
    init({ initialLocale: "en", fallbackLocale: "en" });
});

beforeEach(() => {
    // jsdom doesn't implement the dialog algorithms. The native open state
    // changes synchronously, but the close event can arrive after a reopen.
    dialogs.showModal = function () { this.open = true; };
    dialogs.close = function () {
        if (!this.open) return;
        this.open = false;
        nativeCloseEvents.push(() => this.dispatchEvent(new Event("close")));
    };
    vi.spyOn(window, "scrollTo").mockImplementation(() => {});
    vi.spyOn(files, "readAsDataURLAsync").mockResolvedValue("data:image/jpeg;base64,cGhvdG8=");
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map(component => unmount(component)));
    nativeCloseEvents.length = 0;
    document.body.replaceChildren();
    dialogs.showModal = showModal;
    dialogs.close = close;
    waypoint.set(new Waypoint(0, 0));
    summitLog.set(new SummitLog("2026-11-09"));
    vi.restoreAllMocks();
});

function deferred<T>() {
    let resolve!: (value: T) => void;
    let reject!: (reason: Error) => void;
    const promise = new Promise<T>((yes, no) => { resolve = yes; reject = no; });
    return { promise, resolve, reject };
}

function controlConversion(...held: File[]) {
    const gates = new Map(held.map(file => [file, deferred<File>()]));
    const convert = vi.spyOn(uploads, "convertAssetUploadFile")
        .mockImplementation(file => gates.get(file)?.promise ?? Promise.resolve(file));
    return {
        entered: (file: File) => vi.waitFor(() => expect(convert).toHaveBeenCalledWith(file)),
        resolve: (file: File, converted = file) => gates.get(file)!.resolve(converted),
        reject: (file: File) => gates.get(file)!.reject(new Error("Invalid HEIC")),
    };
}

const photo = (name: string) => new File([name], name, {
    type: name.endsWith(".heic") ? "image/heic" : "image/jpeg",
});

async function drainEvents() {
    // A single event-loop turn drains the controlled promises, Svelte binding
    // updates and Felte validation; no guesses about conversion duration.
    await new Promise(resolve => setTimeout(resolve, 0));
    flushSync();
    await tick();
}

function openDialog(kind: Kind, onsave = vi.fn<Save>()) {
    const isWaypoint = kind === "waypoint";
    const modal = isWaypoint
        ? mount(WaypointModal, { target: document.body, props: { onsave } })
        : mount(SummitLogModal, { target: document.body, props: { onsave } });
    mounted.push(modal);
    flushSync();
    const dialog = document.querySelector<HTMLDialogElement>(isWaypoint ? "#waypoint-modal" : "#summit-log-modal")!;
    const form = () => dialog.querySelector<HTMLFormElement>("form")!;
    const saveButton = () => dialog.querySelector<HTMLButtonElement>('button[type="submit"][form]')!;
    const open = (id: string, ...pending: File[]) => {
        if (isWaypoint) {
            const draft = new Waypoint(46, 7, { id, name: id });
            draft._photos = pending;
            waypoint.set(draft);
        } else {
            const draft = new SummitLog("2026-11-09", { id, text: id });
            draft._photos = pending;
            summitLog.set(draft);
        }
        modal.openModal();
        flushSync();
    };
    open(firstId);
    const felteSubmit = vi.fn();
    const felteSuccess = vi.fn();
    // Felte's own submit event is emitted immediately before it snapshots
    // and validates its form values. Guarding just the callback is too late.
    dialog.addEventListener("feltesubmit", felteSubmit, true);
    dialog.addEventListener("feltesuccess", felteSuccess, true);
    return {
        dialog, onsave, open, felteSubmit, felteSuccess,
        destroy: async () => {
            mounted.splice(mounted.indexOf(modal), 1);
            await unmount(modal);
        },
        save: () => { saveButton().click(); flushSync(); },
        requestSubmit: () => { form().requestSubmit(); flushSync(); },
        pick: (...selected: File[]) => {
            const input = dialog.querySelector<HTMLInputElement>('input[type="file"][multiple]')!;
            Object.defineProperty(input, "files", { configurable: true, value: selected });
            input.dispatchEvent(new Event("change", { bubbles: true }));
            flushSync();
        },
        visiblePhotos: () => dialog.querySelectorAll('button[aria-label="Delete photo"]'),
        preparationAlert: () => dialog.querySelector('[role="alert"]')?.textContent?.trim() ?? "",
        dismiss: (by: "Escape" | "Cancel" | "Close modal") => {
            if (by === "Escape") {
                if (dialog.dispatchEvent(new Event("cancel", { cancelable: true }))) dialog.close();
            } else {
                const area = by === "Cancel" ? saveButton().parentElement! : dialog;
                const button = [...area.querySelectorAll("button")].find(node => node.textContent?.trim() === by);
                button!.click();
            }
            flushSync();
            expect(dialog.open).toBe(false);
        },
    };
}

function expectFiles(draft: Draft, ...expected: File[]) {
    expect(draft._photos?.map(file => file.name) ?? []).toEqual(expected.map(file => file.name));
    expected.forEach((file, index) => expect(draft._photos?.[index]).toBe(file));
}

describe.each(["waypoint", "summit log"] as const)("%s dialog photo save", kind => {
    it("waits before Felte reads both selections and cannot re-enter through submit", async () => {
        const first = photo("one.jpg");
        const second = photo("two.heic");
        const converted = photo("two.jpg");
        const conversion = controlConversion(first, second);
        const saving = deferred<boolean>();
        const ui = openDialog(kind, vi.fn(() => saving.promise));
        ui.pick(first);
        ui.pick(second);
        await conversion.entered(first);
        await conversion.entered(second);

        ui.save();
        ui.requestSubmit();
        await drainEvents();
        expect.soft(ui.felteSubmit).not.toHaveBeenCalled();
        expect.soft(ui.onsave).not.toHaveBeenCalled();
        conversion.resolve(first);
        await drainEvents();
        expect.soft(ui.onsave).not.toHaveBeenCalled();
        conversion.resolve(second, converted);

        await vi.waitFor(() => expect(ui.onsave).toHaveBeenCalled());
        await drainEvents();
        saving.resolve(true);
        await drainEvents();
        expect(ui.onsave).toHaveBeenCalledOnce();
        expectFiles(ui.onsave.mock.calls[0][0], first, converted);
        expect(ui.dialog.open).toBe(false);
    });

    it.each(["Escape", "Cancel", "Close modal"] as const)(
        "discards a held selection after %s and ignores a queued close after reopening",
        async dismissal => {
            const stale = photo("stale.heic");
            const baseline = photo("baseline.jpg");
            const fresh = photo("fresh.jpg");
            const conversion = controlConversion(stale, fresh);
            const ui = openDialog(kind);
            ui.pick(stale);
            await conversion.entered(stale);

            ui.dismiss(dismissal);
            ui.open(nextId, baseline);
            ui.pick(fresh);
            await conversion.entered(fresh);
            nativeCloseEvents.shift()!();
            conversion.resolve(stale, photo("stale.jpg"));
            await drainEvents();
            expect.soft(ui.visiblePhotos()).toHaveLength(1);
            expect(ui.onsave).not.toHaveBeenCalled();

            conversion.resolve(fresh);
            await drainEvents();
            await vi.waitFor(() => expect(ui.visiblePhotos().length).toBeGreaterThanOrEqual(2));
            ui.save();
            await vi.waitFor(() => expect(ui.onsave).toHaveBeenCalledOnce());
            const saved = ui.onsave.mock.calls[0][0];
            expect(saved.id).toBe(nextId);
            expectFiles(saved, baseline, fresh);
        },
    );

    it("abandons a pending submit at close and can save the reopened draft before the old picker settles", async () => {
        const stale = photo("stale.heic");
        const fresh = photo("fresh.jpg");
        const conversion = controlConversion(stale);
        const notify = vi.spyOn(toast, "show_toast").mockImplementation(() => {});
        const ui = openDialog(kind, vi.fn((draft: Draft) => draft.id !== firstId));
        ui.pick(stale);
        await conversion.entered(stale);
        ui.requestSubmit();
        await drainEvents();
        expect.soft(ui.onsave).not.toHaveBeenCalled();

        ui.dismiss("Escape");
        ui.open(nextId);
        nativeCloseEvents.shift()!();
        ui.pick(fresh);
        await vi.waitFor(() => expect(ui.visiblePhotos()).toHaveLength(1));
        ui.save();
        await vi.waitFor(() => expect(ui.onsave.mock.calls.some(([draft]) => draft.id === nextId)).toBe(true));
        conversion.reject(stale);
        await drainEvents();
        expect.soft(notify).not.toHaveBeenCalled();
        expect(ui.preparationAlert()).toBe("");
        expect(ui.onsave).toHaveBeenCalledOnce();
        expectFiles(ui.onsave.mock.calls[0][0], fresh);
    });

    it("reports conversion failure without submitting and preserves the exact sibling File on retry", async () => {
        const broken = photo("broken.heic");
        const sibling = photo("sibling.jpg");
        const conversion = controlConversion(broken);
        const notify = vi.spyOn(toast, "show_toast").mockImplementation(() => {});
        const ui = openDialog(kind, vi.fn<Save>(() => false));
        ui.pick(broken, sibling);
        await conversion.entered(broken);
        ui.save();
        conversion.reject(broken);
        await vi.waitFor(() => expect(ui.visiblePhotos()).toHaveLength(1));
        await drainEvents();

        expect.soft(ui.felteSubmit).not.toHaveBeenCalled();
        expect.soft(ui.felteSuccess).not.toHaveBeenCalled();
        expect.soft(ui.onsave).not.toHaveBeenCalled();
        expect(ui.dialog.open).toBe(true);
        expect(notify).toHaveBeenCalledWith(expect.objectContaining({ type: "error", text: expect.stringContaining(broken.name) }));
        expect(notify).not.toHaveBeenCalledWith(expect.objectContaining({ type: "success" }));
        expect.soft(ui.preparationAlert()).toBe(messages["trail-save-photo-preparation-failed"].replace("{files}", broken.name));
        ui.onsave.mockClear();
        ui.save();
        await vi.waitFor(() => expect(ui.onsave).toHaveBeenCalledOnce());
        expectFiles(ui.onsave.mock.calls[0][0], sibling);
        expect(ui.dialog.open).toBe(true);
        expect(ui.preparationAlert()).toBe("");

        ui.onsave.mockReturnValueOnce(true);
        ui.save();
        await vi.waitFor(() => expect(ui.onsave).toHaveBeenCalledTimes(2));
        expectFiles(ui.onsave.mock.calls[1][0], sibling);
        await vi.waitFor(() => expect(ui.dialog.open).toBe(false));
    });

    it("keeps an inline warning until matching replacements, explicit Save or a new session", async () => {
        const broken = photo("broken.heic");
        const another = photo("another.heic");
        const conversion = controlConversion(broken, another);
        vi.spyOn(toast, "show_toast").mockImplementation(() => {});
        const ui = openDialog(kind);
        ui.pick(broken, another);
        await conversion.entered(broken);
        conversion.reject(broken);
        await conversion.entered(another);
        conversion.reject(another);
        await drainEvents();

        ui.save();
        await drainEvents();
        expect.soft(ui.preparationAlert()).toContain("broken.heic, another.heic");
        expect(ui.onsave).not.toHaveBeenCalled();

        ui.pick(photo("unrelated.jpg"));
        await vi.waitFor(() => expect(ui.visiblePhotos()).toHaveLength(1));
        expect.soft(ui.preparationAlert()).toContain("broken.heic, another.heic");
        ui.pick(photo("broken.jpg"));
        await vi.waitFor(() => expect(ui.visiblePhotos()).toHaveLength(2));
        expect.soft(ui.preparationAlert()).not.toContain("broken.heic");
        expect.soft(ui.preparationAlert()).toContain("another.heic");

        ui.dismiss("Close modal");
        ui.open(nextId);
        nativeCloseEvents.shift()!();
        expect(ui.preparationAlert()).toBe("");
        expect(ui.onsave).not.toHaveBeenCalled();
    });

    it("does not close a newer dialog when the previous save callback returns", async () => {
        const oldSave = deferred<boolean>();
        const ui = openDialog(kind, vi.fn(() => oldSave.promise));
        ui.save();
        await vi.waitFor(() => expect(ui.onsave).toHaveBeenCalledOnce());
        ui.dismiss("Close modal");
        ui.open(nextId);
        nativeCloseEvents.shift()!();
        oldSave.resolve(true);
        await drainEvents();
        expect(ui.dialog.open).toBe(true);
        expect(ui.onsave).toHaveBeenCalledOnce();
    });

    it("invalidates a waiting submit and its picker when unmounted", async () => {
        const stale = photo("unmounted.heic");
        const conversion = controlConversion(stale);
        const notify = vi.spyOn(toast, "show_toast").mockImplementation(() => {});
        const ui = openDialog(kind, vi.fn<Save>(() => false));
        ui.pick(stale);
        await conversion.entered(stale);
        ui.requestSubmit();
        await drainEvents();

        await ui.destroy();
        conversion.reject(stale);
        await drainEvents();
        expect.soft(notify).not.toHaveBeenCalled();
        expect(ui.onsave).not.toHaveBeenCalled();
    });
});

it("ignores a waypoint location result from a saved photo in a closed dialog", async () => {
    const coordinates = deferred<exif.GPSCoordinates>();
    const read = vi.spyOn(exif, "extractGPSCoordinates").mockReturnValue(coordinates.promise);
    const ui = openDialog("waypoint");
    waypoint.set(new Waypoint(46, 7, { id: firstId, photos: ["/api/v1/files/assets/fixture/original.jpg"] }));
    flushSync();
    ui.dialog.querySelector<HTMLButtonElement>('button[aria-label="Get EXIF coordinates"]')!.click();
    expect(read).toHaveBeenCalledWith("/api/v1/files/assets/fixture/original.jpg");
    ui.dismiss("Cancel");
    ui.open(nextId);
    nativeCloseEvents.shift()!();
    coordinates.resolve({ lat: 20, lon: 30 });
    await drainEvents();

    ui.save();
    await vi.waitFor(() => expect(ui.onsave).toHaveBeenCalledOnce());
    expect(ui.onsave.mock.calls[0][0]).toMatchObject({ id: nextId, lat: 46, lon: 7 });
});
