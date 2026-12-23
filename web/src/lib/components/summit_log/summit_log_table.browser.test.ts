import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block, ViewerBlock } from "#lib/models/block.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import ReportHost from "../report/report_host.svelte";
import SummitLogTable from "./summit_log_table.svelte";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: { params: {}, url: new URL("https://wanderer.test/"), data: { settings: { unit: "metric" } } },
}));
vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "http://backend.example",
    PUBLIC_PRIVATE_INSTANCE: undefined,
    PUBLIC_DISABLE_SIGNUP: undefined,
    PUBLIC_MAP_MAX_POLYLINES: undefined,
}));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/block_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/block_store.ts")>()),
    blocks_create: vi.fn(),
    blocks_delete: vi.fn(),
    blocks_for: vi.fn(),
}));
vi.mock("../trail/map_with_elevation_maplibre.svelte", () => ({ default: () => {} }));
vi.mock("#lib/stores/trail_store.ts", () => ({ fetchGPX: vi.fn() }));
vi.mock("#lib/util/gpx_util.ts", () => ({ gpx2trail: vi.fn() }));
vi.mock("maplibre-gl", () => ({}));
vi.mock("../photo/photo_gallery.svelte", () => ({ default: () => {} }));

const VIEWER = "vvvvvvvvvvvvvvv";
const BOB = "bbbbbbbbbbbbbbb";
const EVE = "eeeeeeeeeeeeeee";

function log(id: string, author: string, name: string | null, fields: Partial<SummitLog> = {}): SummitLog {
    return {
        id,
        author,
        date: "2026-03-01",
        photos: [],
        distance: 1000,
        iri: `https://wanderer.test/api/v1/summit-log/${id}`,
        expand: name ? { author: { id: author, preferred_username: name, is_local: true, domain: "wanderer.test" } } : {},
        ...fields,
    } as unknown as SummitLog;
}

const bobsLog = log("llllllllllllll1", BOB, "bob");
const evesLog = log("llllllllllllll2", EVE, "eve");
const ownLog = log("llllllllllllll3", VIEWER, "me");
const strayLog = log("llllllllllllll4", BOB, null);
const bobsBlock: ViewerBlock = { id: "kkkkkkkkkkkkkkk", created: "2026-12-02T10:00:00Z" };
const blockedBobsLog = log("llllllllllllll5", BOB, "bob", { viewer_block: bobsBlock });
const blockOfBob = { id: "kkkkkkkkkkkkkkk", blocker: VIEWER, blocked: BOB } as Block;
const blockOfEve = { id: "kkkkkkkkkkkkkk2", blocker: VIEWER, blocked: EVE } as Block;

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });

    HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
        this.setAttribute("open", "");
    };
    HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
        this.removeAttribute("open");
        this.dispatchEvent(new Event("close"));
    };
    Element.prototype.animate = vi.fn(() => ({
        cancel: vi.fn(),
        finish: vi.fn(),
        finished: Promise.resolve(),
        set onfinish(handler: (() => void) | null) {
            if (handler) queueMicrotask(handler);
        },
    })) as unknown as typeof Element.prototype.animate;
});

beforeEach(() => {
    window.scrollTo = vi.fn() as unknown as typeof window.scrollTo;
    currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: VIEWER } as never);
    vi.mocked(blocks_create).mockImplementation(async (actorId: string) => (actorId === EVE ? blockOfEve : blockOfBob));
    vi.mocked(blocks_for).mockResolvedValue(blockOfBob);
    vi.mocked(blocks_delete).mockResolvedValue(undefined as never);
});

afterEach(async () => {
    closeReport();
    closeBlockDialog();
    blockDialog.pendingActorId = null;
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.resetAllMocks();
    currentUser.set(null as never);
});

async function settle() {
    for (let i = 0; i < 6; i++) await tick();
}

async function settleBlock() {
    await settle();
    await vi.waitFor(() => expect(blockDialog.pendingActorId).toBeNull());
    await settle();
}

function mountTable(summitLogs: SummitLog[], props: Record<string, unknown> = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(
        mount(SummitLogTable, {
            target,
            props: { summitLogs, handle: "@bob@wanderer.test", showAuthor: true, showMenu: true, ...props },
        }),
        mount(ReportHost, { target }),
    );
    flushSync();
    return target;
}

const rowOf = (target: HTMLElement, id: string) => target.querySelector<HTMLElement>(`tr[data-log-id="${id}"]`)!;
const trigger = (row: HTMLElement) => row.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]');
const menuTexts = (row: HTMLElement) => [...row.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());
const headerCells = (target: HTMLElement) => [...target.querySelectorAll("thead th")];

async function openMenu(row: HTMLElement) {
    trigger(row)!.click();
    await settle();
}

function choose(row: HTMLElement, name: string) {
    [...row.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === name)!.click();
}

function confirmDialog() {
    [...document.querySelectorAll<HTMLButtonElement>("dialog[open] button")]
        .find((b) => b.textContent?.trim() === "Block user")!
        .click();
}

describe("the menu on a row by somebody else", () => {
    it("holds Report summit log and Block user behind a labelled trigger", async () => {
        const target = mountTable([bobsLog]);
        const row = rowOf(target, bobsLog.id!);
        const button = trigger(row)!;

        expect(button.getAttribute("aria-haspopup")).toBe("menu");
        expect(button.getAttribute("aria-expanded")).toBe("false");
        expect(button.classList.contains("btn-icon")).toBe(true);
        await openMenu(row);

        expect(button.getAttribute("aria-expanded")).toBe("true");
        expect(menuTexts(row)).toEqual(["Report summit log", "Block user"]);
        expect(row.querySelector('[role="separator"]')).toBeNull();
    });

    it("works in a table with exactly one row", async () => {
        const target = mountTable([evesLog]);
        const row = rowOf(target, evesLog.id!);

        expect(target.querySelectorAll("tbody tr[data-log-id]")).toHaveLength(1);
        await openMenu(row);
        expect(menuTexts(row)).toEqual(["Report summit log", "Block user"]);
    });

    it("offers Unblock user for a log that carries the block only", async () => {
        const target = mountTable([blockedBobsLog, evesLog]);

        await openMenu(rowOf(target, blockedBobsLog.id!));
        expect(menuTexts(rowOf(target, blockedBobsLog.id!))).toEqual(["Report summit log", "Unblock user"]);

        await openMenu(rowOf(target, evesLog.id!));
        expect(menuTexts(rowOf(target, evesLog.id!))).toEqual(["Report summit log", "Block user"]);
    });

    it("gives the menu column a header cell named Actions for screen readers", () => {
        const target = mountTable([bobsLog]);
        const cells = headerCells(target);

        expect(cells.at(-1)?.textContent?.trim()).toBe("Actions");
        expect(cells.at(-1)?.querySelector(".sr-only")).not.toBeNull();
        expect(cells.at(-1)?.classList.contains("relative")).toBe(true);
    });

    it("renders a log without an expanded author without a menu and without an error", () => {
        const target = mountTable([strayLog, bobsLog]);
        const stray = rowOf(target, strayLog.id!);

        expect(stray).not.toBeNull();
        expect(trigger(stray)).toBeNull();
        expect(trigger(rowOf(target, bobsLog.id!))).not.toBeNull();
    });
});

describe("own rows, visitors and tables without a menu", () => {
    it("keeps Edit and Delete on an own row and they still call back", async () => {
        const onedit = vi.fn();
        const ondelete = vi.fn();
        const target = mountTable([ownLog, bobsLog], { onedit, ondelete });
        const row = rowOf(target, ownLog.id!);

        await openMenu(row);
        expect(menuTexts(row)).toEqual(["Edit", "Delete"]);
        choose(row, "Edit");
        await settle();
        expect(onedit).toHaveBeenCalledExactlyOnceWith(ownLog);

        await openMenu(row);
        choose(row, "Delete");
        await settle();
        expect(ondelete).toHaveBeenCalledExactlyOnceWith(ownLog);
    });

    it("shows no menu and no header cell to a signed-out visitor", () => {
        currentUser.set(null as never);
        const target = mountTable([bobsLog]);

        expect(trigger(rowOf(target, bobsLog.id!))).toBeNull();
        expect(target.querySelector('thead [class*="sr-only"]')).toBeNull();
        expect(target.querySelectorAll("button[aria-haspopup]")).toHaveLength(0);
    });

    it("renders as before without showMenu, as on the stats page", () => {
        const target = mountTable([ownLog, bobsLog], { showMenu: false });

        expect(target.querySelectorAll("button[aria-haspopup]")).toHaveLength(0);
        expect(target.textContent).not.toContain("Actions");
        expect(target.querySelectorAll("tbody tr[data-log-id]")).toHaveLength(2);
    });

    it("keeps the separator row as wide as the cells", () => {
        const target = mountTable([bobsLog]);
        const separator = rowOf(target, bobsLog.id!).nextElementSibling!.querySelector("td")!;
        const cells = rowOf(target, bobsLog.id!).querySelectorAll("td").length;

        expect(Number(separator.getAttribute("colspan"))).toBe(cells);
    });
});

describe("choosing an entry", () => {
    it("opens the report dialog for this log and hands the block row and the id to the parent", async () => {
        const onblocked = vi.fn();
        const target = mountTable([bobsLog], { onblocked });
        const row = rowOf(target, bobsLog.id!);
        await openMenu(row);
        choose(row, "Report summit log");
        await settle();

        expect(reportDialog.target).toMatchObject({
            kind: "summit_log",
            id: bobsLog.id,
            acct: "@bob@wanderer.test",
            authorId: BOB,
            authorBlocked: false,
        });
        expect(reportDialog.target?.title).toMatch(/^Summit log on .*2026/);
        await reportDialog.target!.onblocked!(blockOfBob);
        expect(onblocked).toHaveBeenCalledExactlyOnceWith(blockOfBob, bobsLog.id);
    });

    it("blocks the author of the row whose menu was used", async () => {
        const onblocked = vi.fn();
        const target = mountTable([bobsLog, evesLog], { onblocked });
        const row = rowOf(target, evesLog.id!);
        await openMenu(row);
        choose(row, "Block user");
        await settle();

        const dialog = document.querySelector<HTMLDialogElement>("dialog[open]")!;
        expect(dialog.querySelector("h3")?.textContent?.trim()).toBe("Block @eve@wanderer.test?");
        confirmDialog();
        await settleBlock();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(EVE);
        expect(onblocked).toHaveBeenCalledExactlyOnceWith(blockOfEve, evesLog.id);
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("asks the parent to unblock the log when it gave a step", async () => {
        const onunblock = vi.fn();
        const target = mountTable([blockedBobsLog], { onunblock });
        const row = rowOf(target, blockedBobsLog.id!);
        await openMenu(row);
        choose(row, "Unblock user");
        await settle();

        expect(onunblock).toHaveBeenCalledExactlyOnceWith(blockedBobsLog);
        expect(blocks_delete).not.toHaveBeenCalled();
    });

    it("removes the block the log carries when the parent gave no step", async () => {
        const target = mountTable([blockedBobsLog]);
        const row = rowOf(target, blockedBobsLog.id!);
        await openMenu(row);
        choose(row, "Unblock user");
        await settle();

        expect(blocks_for).not.toHaveBeenCalled();
        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(bobsBlock);
    });

    it("hands the report dialog the blocked state of a log that carries a block", async () => {
        const target = mountTable([blockedBobsLog, evesLog]);

        const blocked = rowOf(target, blockedBobsLog.id!);
        await openMenu(blocked);
        choose(blocked, "Report summit log");
        await settle();
        expect(reportDialog.target).toMatchObject({ authorId: BOB, authorBlocked: true });
    });
});
