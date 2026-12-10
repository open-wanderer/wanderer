import { flushSync, mount, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { SummitLog } from "#lib/models/summit_log.ts";
import { Trail } from "#lib/models/trail.ts";
import { Waypoint } from "#lib/models/waypoint.ts";
import { summitLog } from "#lib/stores/summit_log_store.ts";
import { trails_update } from "#lib/stores/trail_store.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import { waypoint } from "#lib/stores/waypoint_store.ts";
import { cloneDeep } from "#lib/util/deep_util.ts";
import { copyTrailEditorValues } from "#lib/util/trail_editor_util.ts";
import SummitLogModal from "../summit_log/summit_log_modal.svelte";
import WaypointModal from "../waypoint/waypoint_modal.svelte";

vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "http://127.0.0.1:8090",
    PUBLIC_MAP_MAX_POLYLINES: undefined,
    PUBLIC_PRIVATE_INSTANCE: undefined,
}));

// The unrelated GPX map needs WebGL. Keep the outer modals, Felte, actual
// save callbacks and PhotoPicker running in jsdom.
vi.mock("../trail/trail_picker.svelte", () => ({ default: () => {} }));

const actor = "actor0000000001";
const trailId = "trail0000000001";
const dialogs = HTMLDialogElement.prototype;
const { showModal, close } = dialogs;
const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => { addMessages("en", messages); init({ initialLocale: "en", fallbackLocale: "en" }); });
afterEach(async () => {
    await Promise.all(mounted.splice(0).map(component => unmount(component)));
    document.body.replaceChildren();
    dialogs.showModal = showModal;
    dialogs.close = close;
    waypoint.set(new Waypoint(0, 0));
    summitLog.set(new SummitLog("2026-11-09"));
    currentUser.set(null);
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
});

it.each(["waypoint", "summit log"] as const)(
    "%s modal keeps the upload key through commit → lost reply → reopen and save → retry",
    async kind => {
        dialogs.showModal = function () { this.open = true; };
        dialogs.close = function () { this.open = false; };
        vi.spyOn(window, "scrollTo").mockImplementation(() => {});
        // Node's structuredClone turns a jsdom File into {}. Simulate the
        // browser behavior for a cloned selection: new, valid File objects.
        const clone = globalThis.structuredClone;
        vi.stubGlobal("structuredClone", (value: unknown) => {
            if (value && typeof value === "object" && "_photos" in value && Array.isArray(value._photos)) {
                const { _photos, ...fields } = value;
                return {
                    ...clone(fields),
                    _photos: _photos.map((file: File) => new File([file], file.name, { type: file.type, lastModified: file.lastModified })),
                };
            }
            return clone(value);
        });

        currentUser.set({ id: "user00000000001", collectionId: "users", collectionName: "users", actor, password: "unused" });
        const makePick = () => new File(["same bytes"], "outing.jpg", { type: "image/jpeg" });
        const picked = makePick();
        const [cloned] = cloneDeep({ _photos: [picked] })._photos;
        expect(cloned).toBeInstanceOf(File);
        expect(cloned).not.toBe(picked);

        const isWaypoint = kind === "waypoint";
        const child = isWaypoint
            ? new Waypoint(46, 7, { id: "point0000000001" })
            : new SummitLog("2026-11-09", { id: "entry0000000001" });
        Object.assign(child, { trail: trailId, author: actor });
        const before = new Trail("Outing", { id: trailId, public: false, completed: true, photos: [] });
        before.author = actor;
        before.expand = isWaypoint ? { waypoints_via_trail: [child as Waypoint] } : { summit_logs_via_trail: [child as SummitLog] };
        const pending = copyTrailEditorValues(before);
        const childOf = (trail: Trail) => (isWaypoint ? trail.expand?.waypoints_via_trail?.[0] : trail.expand?.summit_logs_via_trail?.[0])!;
        childOf(pending)._photos = [picked];

        const receipts = new Map<string, { id: string; file: string; collectionId: string }>();
        const keys: string[] = [];
        const urls = () => Array.from(receipts.values(), asset => `/api/v1/files/assets/${asset.id}/${asset.file}`);
        const childSnapshot = () => ({ ...child, _photos: undefined, photos: urls() });
        const trailSnapshot = () => ({
            ...before, expand: isWaypoint ? { waypoints_via_trail: [childSnapshot()] } : { summit_logs_via_trail: [childSnapshot()] },
        });
        vi.stubGlobal("fetch", async (input: RequestInfo | URL, options?: RequestInit) => {
            const path = new URL(String(input), "https://local.test").pathname;
            if (path.startsWith("/api/v1/federation/")) return Response.json({ status: "not_federated" });
            if (path === `/api/v1/waypoint/${child.id}` || path === `/api/v1/summit-log/form/${child.id}`) return Response.json(childSnapshot());
            if (path === `/api/v1/trail/form/${trailId}` || path === `/api/v1/trail/${trailId}`) return Response.json(trailSnapshot());
            if (path === "/api/v1/assets" && options?.method === "PUT") {
                const form = options.body as FormData;
                expect(form.get(isWaypoint ? "waypoint" : "summit_log")).toBe(child.id);
                const [key] = form.getAll("uploadKeys") as string[];
                expect(key).toMatch(/^[0-9a-f]{32}$/);
                keys.push(key);
                let receipt = receipts.get(key);
                if (!receipt) {
                    receipt = { id: `asset${String(receipts.size + 1).padStart(10, "0")}`, file: picked.name, collectionId: "assets" };
                    receipts.set(key, receipt);
                }
                if (keys.length === 1) throw new TypeError("Reply lost after storing the asset");
                return Response.json([receipt]);
            }
            throw new Error(`Unexpected ${options?.method ?? "GET"} ${path}`);
        });

        await expect(trails_update(before, pending)).rejects.toBeDefined();
        expect(receipts.size).toBe(1);
        const originalDraft = childOf(pending);
        const originalFiles = originalDraft._photos!;
        expect(originalFiles[0]).toBe(picked);

        const supplyDraft = (draft: Waypoint | SummitLog) => {
            if (isWaypoint) waypoint.set(draft as Waypoint);
            else summitLog.set(draft as SummitLog);
        };
        const onsave = vi.fn((draft: Waypoint | SummitLog) => {
            if (isWaypoint) pending.expand!.waypoints_via_trail = [draft as Waypoint];
            else pending.expand!.summit_logs_via_trail = [draft as SummitLog];
        });
        supplyDraft(originalDraft);
        const modal = isWaypoint
            ? mount(WaypointModal, { target: document.body, props: { onsave } })
            : mount(SummitLogModal, { target: document.body, props: { onsave } });
        mounted.push(modal);
        flushSync();
        const dialog = document.querySelector<HTMLDialogElement>(isWaypoint ? "#waypoint-modal" : "#summit-log-modal")!;
        const open = (draft: Waypoint | SummitLog) => {
            supplyDraft(draft);
            modal.openModal();
            flushSync();
        };
        const visiblePhotos = () => dialog.querySelectorAll<HTMLButtonElement>('button[aria-label="Delete photo"]');
        const saveButton = () => dialog.querySelector<HTMLButtonElement>(`button[form="${isWaypoint ? "waypoint-form" : "summit-log-form"}"]`)!;
        const save = () => saveButton().click();

        open(originalDraft);
        await vi.waitFor(() => expect(visiblePhotos()).toHaveLength(1));
        visiblePhotos()[0].click();
        await vi.waitFor(() => expect(visiblePhotos()).toHaveLength(0));
        [...saveButton().parentElement!.querySelectorAll("button")].find(button => button.textContent?.trim() === "Cancel")!.click();
        expect(dialog.open).toBe(false);
        expect(onsave).not.toHaveBeenCalled();
        expect(originalDraft._photos).toBe(originalFiles);
        expect(originalFiles[0]).toBe(picked);

        open(originalDraft);
        save();
        await vi.waitFor(() => expect(onsave).toHaveBeenCalledOnce());
        expect(onsave.mock.calls[0][0]._photos).not.toBe(originalFiles);
        expect(onsave.mock.calls[0][0]._photos?.[0]).toBe(picked);
        const saved = await trails_update(before, pending);
        expect(keys).toEqual([keys[0], keys[0]]);
        expect(receipts.size).toBe(1);
        expect(childOf(saved).photos).toEqual(urls());

        // An ordinary picker change choosing the same bytes is a new intent.
        open(childOf(saved));
        await vi.waitFor(() => expect(visiblePhotos()).toHaveLength(1));
        const repicked = makePick();
        const input = dialog.querySelector<HTMLInputElement>('input[type="file"][multiple]')!;
        Object.defineProperty(input, "files", { configurable: true, value: [repicked] });
        input.dispatchEvent(new Event("change", { bubbles: true }));
        await vi.waitFor(() => expect(visiblePhotos()).toHaveLength(2));
        save();
        await vi.waitFor(() => expect(onsave).toHaveBeenCalledTimes(2));
        expect(onsave.mock.calls[1][0]._photos?.[0]).toBe(repicked);
        const added = await trails_update(saved, pending);
        expect(keys).toHaveLength(3);
        expect(keys[2]).not.toBe(keys[0]);
        expect(receipts.size).toBe(2);
        expect(childOf(added).photos).toEqual(urls());
    },
);
