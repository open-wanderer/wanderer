import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, expect, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { SummitLog } from "#lib/models/summit_log.ts";
import { Trail } from "#lib/models/trail.ts";
import { summitLog, summitLogs } from "#lib/stores/summit_log_store.ts";
import * as toasts from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import TrailInfoPanel from "../trail/trail_info_panel.svelte";

vi.hoisted(() => {
    window.matchMedia ??= (media => ({
        media, matches: false, onchange: null, addListener() {}, removeListener() {},
        addEventListener() {}, removeEventListener() {}, dispatchEvent: () => true,
    }));
});
vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "https://a.example",
    PUBLIC_MAP_MAX_POLYLINES: undefined,
    PUBLIC_PRIVATE_INSTANCE: undefined,
}));
vi.mock("$app/state", () => ({ page: { url: new URL("https://a.example"), data: {}, state: {} } }));
vi.mock("$app/navigation", () => ({ goto: vi.fn() }));
vi.mock("$env/dynamic/public", () => ({ env: {} }));
// Keep the panel, native controls, picker, Felte and stores real.
vi.mock("../trail/trail_picker.svelte", () => ({ default: () => ({}) }));
vi.mock("../trail/map_with_elevation_maplibre.svelte", () => ({ default: () => ({}) }));
vi.mock("../trail/trail_dropdown.svelte", () => ({ default: () => ({}) }));
vi.mock("svelte/transition", () => ({ fly: () => ({ duration: 0 }), fade: () => ({ duration: 0 }), slide: () => ({ duration: 0 }) }));

const actor = "actor0000000001";
const trailID = "trail0000000001";
export const aID = "entry0000000001";
export const bID = "entry0000000002";
export const date = "2026-11-09";
export const formPath = "/api/v1/summit-log/form";
export const assetsPath = "/api/v1/assets";
export const mounted: ReturnType<typeof mount>[] = [];
export const closeEvents: (() => void)[] = [];
const opens: string[] = [];
const dialogs = HTMLDialogElement.prototype;
const { showModal, close } = dialogs;

beforeAll(() => {
    addMessages("en", messages);
    init({ initialLocale: "en", fallbackLocale: "en" });
});

beforeEach(() => {
    dialogs.showModal = function () {
        this.open = true;
        opens.push(this.id);
    };
    dialogs.close = function () {
        if (!this.open) return;
        this.open = false;
        closeEvents.push(() => this.dispatchEvent(new Event("close")));
    };
    vi.spyOn(window, "scrollTo").mockImplementation(() => {});
    currentUser.set({ id: "user00000000001", actor, collectionName: "users", collectionId: "users", password: "unused" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map(component => unmount(component)));
    closeEvents.length = opens.length = 0;
    document.body.replaceChildren();
    dialogs.showModal = showModal;
    dialogs.close = close;
    currentUser.set(null);
    summitLog.set(new SummitLog(date));
    summitLogs.set([]);
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
});

export function deferred<T>() {
    let finish!: (value: T) => void;
    const result = new Promise<T>(resolve => { finish = resolve; });
    return { result, finish };
}

export function savedEntry(id: string, text: string, photos: string[] = []) {
    return Object.assign(new SummitLog(date, { id, text: `<p>${text}</p>`, photos }), { trail: trailID, author: actor });
}

type Wire = (path: string, init: RequestInit) => Response | Promise<Response>;

export async function panel({
    entries = [], completed = false, owner = true, wire,
}: { entries?: SummitLog[] | (() => SummitLog[]), completed?: boolean, owner?: boolean, wire: Wire }) {
    const notify = vi.spyOn(toasts, "show_toast").mockImplementation(() => {});
    const requests = vi.fn(wire);
    const list = vi.fn(() => typeof entries === "function" ? entries() : entries);
    vi.stubGlobal("fetch", async (input: RequestInfo | URL, init?: RequestInit) => {
        const { pathname } = new URL(String(input), "https://a.example");
        if (pathname === "/api/v1/summit-log" && init?.method === "GET") return Response.json({ items: list() });
        if (pathname.startsWith("/api/v1/federation/")) return Response.json({ status: "not_federated" });
        return await requests(pathname, init ?? {});
    });
    const trail = new Trail("Summit test", { id: trailID, completed });
    trail.author = owner ? actor : "another00000001";
    const target = document.body.appendChild(document.createElement("div"));
    const instance = mount(TrailInfoPanel, { target, props: { initTrail: trail, mode: "map", handle: "@hiker" } });
    mounted.push(instance);
    await vi.waitFor(() => expect(target.querySelector("table")).toBeTruthy());

    const modal = target.querySelector<HTMLDialogElement>("#summit-log-modal")!;
    const prompt = target.querySelector<HTMLDialogElement>("#mark-trail-as-completed-modal")!;
    const confirm = target.querySelector<HTMLDialogElement>("#confirm-summit-log-delete-modal")!;
    const button = (area: HTMLElement, name: string) => [...area.querySelectorAll<HTMLButtonElement>("button")]
        .find(button => button.textContent?.trim() === name)!;
    const save = () => modal.querySelector<HTMLButtonElement>('button[type="submit"][form="summit-log-form"]')!;
    const form = modal.querySelector<HTMLFormElement>("#summit-log-form")!;
    const rows = () => [...target.querySelectorAll("table tbody tr")]
        .filter(row => row.querySelector('button[aria-label="Open dropdown"]'));
    const rowAction = async (label: string, choice: string) => {
        const row = rows().find(row => row.textContent?.includes(label))!;
        expect(row, label).toBeDefined();
        row.querySelector<HTMLButtonElement>('button[aria-label="Open dropdown"]')!.click();
        flushSync();
        const action = [...row.querySelectorAll<HTMLElement>("li.menu-item")].find(li => li.textContent?.trim() === choice);
        expect(action).toBeDefined();
        action!.click();
        flushSync();
        await tick();
    };
    return {
        modal, prompt, confirm, requests, notify, save, form, rows,
        draftText: () => modal.querySelector(".tiptap")!.textContent,
        photoCards: () => modal.querySelectorAll<HTMLButtonElement>('[aria-label="Delete photo"]'),
        promptCount: () => opens.filter(id => id === prompt.id).length,
        add: async () => { button(target, messages["add-entry"]).click(); flushSync(); await tick(); },
        edit: (label: string) => rowAction(label, messages.edit),
        remove: (label: string) => rowAction(label, messages.delete),
        refetch: async () => {
            const last = list.mock.calls.length;
            const tabs = target.querySelector<HTMLElement>("#tabs")!;
            button(tabs, messages.photos).click();
            flushSync();
            button(tabs, messages["summit-book"]).click();
            flushSync();
            await vi.waitFor(() => expect(list).toHaveBeenCalledTimes(last + 1));
            await vi.waitFor(() => expect(target.querySelector("table")).toBeTruthy());
        },
        pick: (...files: File[]) => {
            const input = modal.querySelector<HTMLInputElement>('input[type="file"][multiple]')!;
            Object.defineProperty(input, "files", { configurable: true, value: files });
            input.dispatchEvent(new Event("change", { bubbles: true }));
            flushSync();
        },
        dismiss: () => { modal.querySelector<HTMLButtonElement>('button.btn-icon')!.click(); flushSync(); },
        declineCompletion: () => { button(prompt, messages.no).click(); flushSync(); },
        destroy: async () => {
            mounted.splice(mounted.indexOf(instance), 1);
            await unmount(instance);
        },
    };
}

export function unavailable() {
    return Response.json({ message: "Test transport refused the save" }, { status: 503 });
}
