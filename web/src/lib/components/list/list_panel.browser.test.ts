import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import type { List } from "#lib/models/list.ts";
import type { Trail } from "#lib/models/trail.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import ReportHost from "../report/report_host.svelte";
import ListPanel from "./list_panel.svelte";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: { params: {}, url: new URL("https://wanderer.test/lists"), data: {} },
}));
vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "http://backend.example",
    PUBLIC_PRIVATE_INSTANCE: undefined,
    PUBLIC_DISABLE_SIGNUP: undefined,
    PUBLIC_MAP_MAX_POLYLINES: undefined,
}));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/theme_store.ts", async () => {
    const { writable } = await import("svelte/store");
    return { theme: writable("light") };
});
vi.mock("#lib/stores/block_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/block_store.ts")>()),
    blocks_create: vi.fn(),
    blocks_delete: vi.fn(),
    blocks_for: vi.fn(),
}));
vi.mock("../share_info.svelte", () => ({ default: () => {} }));

const VIEWER = "vvvvvvvvvvvvvvv";
const AUTHOR = "bbbbbbbbbbbbbbb";
const block = { id: "kkkkkkkkkkkkkkk", blocker: VIEWER, blocked: AUTHOR } as Block;
const viewerBlock = { id: "kkkkkkkkkkkkkkk", created: "2026-12-01 10:00:00.000Z" };

const trail = {
    id: "ttttttttttttttt",
    name: "Ridge walk",
    author: AUTHOR,
    public: true,
    photos: [],
    tags: [],
    iri: "https://wanderer.test/api/v1/trail/ttttttttttttttt",
    expand: { author: { id: AUTHOR, preferred_username: "bob" } },
} as unknown as Trail;

const list = {
    id: "lllllllllllllll",
    name: "Weekend list",
    author: AUTHOR,
    public: true,
    description: "",
    iri: "https://wanderer.test/api/v1/list/lllllllllllllll",
    trails: [trail.id],
    expand: { author: { id: AUTHOR, preferred_username: "bob" }, trails: [trail] },
} as unknown as List;

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    window.scrollTo = vi.fn() as unknown as typeof window.scrollTo;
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
    currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: VIEWER } as never);
    vi.mocked(blocks_create).mockResolvedValue(block);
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

function mountPanel(props: Record<string, unknown> = {}, record: List = list) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(
        mount(ListPanel, { target, props: { list: record, ...props } }),
        mount(ReportHost, { target }),
    );
    flushSync();
    return target;
}

const trigger = (target: HTMLElement) =>
    target.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]');
const menuTexts = (target: HTMLElement) =>
    [...target.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());
const separators = (target: HTMLElement) => target.querySelectorAll('[role="separator"]');

async function openMenu(target: HTMLElement) {
    trigger(target)!.click();
    await settle();
}

function choose(target: HTMLElement, name: string) {
    [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === name)!.click();
}

describe("the menu of somebody else's list", () => {
    it("holds Report list and Block user for a signed-in reader and no separator", async () => {
        const target = mountPanel();
        await openMenu(target);

        expect(menuTexts(target)).toEqual(["Report list", "Block user"]);
        expect(separators(target)).toHaveLength(0);
    });

    it("puts Report list and Block user after a separator below the items the reader may use", async () => {
        const shared = {
            ...list,
            expand: { ...list.expand, list_share_via_list: [{ permission: "edit", actor: VIEWER }] },
        } as unknown as List;
        const target = mountPanel({}, shared);
        await openMenu(target);

        expect(menuTexts(target)).toEqual(["Edit", "Report list", "Block user"]);
        const order = [...target.querySelectorAll('[role="menuitem"], [role="separator"]')].map(
            (item) => item.getAttribute("role") === "separator" ? "-" : item.textContent?.trim(),
        );
        expect(order).toEqual(["Edit", "-", "Report list", "Block user"]);
    });

    it("holds Report list and Unblock user for a list that carries the viewer's block", async () => {
        const target = mountPanel({}, { ...list, viewer_block: viewerBlock } as List);
        await openMenu(target);

        expect(menuTexts(target)).toEqual(["Report list", "Unblock user"]);
    });

    it("leaves the owner's menu as it was", async () => {
        currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: AUTHOR } as never);
        const target = mountPanel();
        await openMenu(target);

        expect(menuTexts(target)).toEqual(["Share", "Edit", "Delete"]);
        expect(separators(target)).toHaveLength(0);
    });

    it("has no menu for a signed-out visitor", () => {
        currentUser.set(null as never);
        const target = mountPanel();

        expect(trigger(target)).toBeNull();
    });

    it("has no menu for a list without a named author", () => {
        const target = mountPanel({}, { ...list, expand: { trails: [trail] } } as unknown as List);

        expect(trigger(target)).toBeNull();
    });

    it("has a trigger named by the translated label that follows the menu", async () => {
        const target = mountPanel();
        const button = trigger(target)!;

        expect(button.getAttribute("aria-haspopup")).toBe("menu");
        expect(button.getAttribute("aria-expanded")).toBe("false");
        button.click();
        await settle();
        expect(button.getAttribute("aria-expanded")).toBe("true");
    });
});

describe("the trail count", () => {
    const heading = (target: HTMLElement) => target.querySelector("h5")?.textContent?.replace(/\s+/g, " ").trim();

    it("counts the trails the list shows, not the ids it stores", () => {
        const hidden = { ...list, trails: [trail.id, "hhhhhhhhhhhhhhh"] } as unknown as List;
        expect(heading(mountPanel({}, hidden))).toBe("1 Trail");
    });

    it("counts none for a list whose trails are all hidden", () => {
        const empty = {
            ...list,
            trails: [trail.id],
            expand: { ...list.expand, trails: [] },
        } as unknown as List;
        expect(heading(mountPanel({}, empty))).toBe("0 Trails");
    });
});

describe("choosing an entry", () => {
    it("opens the report dialog for the list with the author's handle", async () => {
        const target = mountPanel();
        await openMenu(target);
        choose(target, "Report list");
        await settle();

        expect(reportDialog.target).toMatchObject({
            kind: "list",
            id: list.id,
            title: "Weekend list",
            acct: "@bob@wanderer.test",
            authorId: AUTHOR,
            authorBlocked: false,
        });
    });

    it("tells the report dialog the author is blocked when the list carries a block", async () => {
        const target = mountPanel({}, { ...list, viewer_block: viewerBlock } as List);
        await openMenu(target);
        choose(target, "Report list");
        await settle();

        expect(reportDialog.target).toMatchObject({ authorBlocked: true });
    });

    it("asks in the shared dialog and hands the block row to onblocked", async () => {
        const onblocked = vi.fn();
        const target = mountPanel({ onblocked });
        await openMenu(target);
        choose(target, "Block user");
        await settle();

        const dialog = document.querySelector<HTMLDialogElement>("dialog[open]")!;
        expect(dialog.querySelector("h3")?.textContent?.trim()).toBe("Block @bob@wanderer.test?");
        [...dialog.querySelectorAll<HTMLButtonElement>("button")].find((b) => b.textContent?.trim() === "Block user")!.click();
        await settleBlock();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(AUTHOR);
        expect(onblocked).toHaveBeenCalledExactlyOnceWith(block);
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("calls onunblock for Unblock user and deletes the block the list carries without one", async () => {
        const blockedList = { ...list, viewer_block: viewerBlock } as List;
        const onunblock = vi.fn();
        const withStep = mountPanel({ onunblock }, blockedList);
        await openMenu(withStep);
        choose(withStep, "Unblock user");
        await settle();
        expect(onunblock).toHaveBeenCalledOnce();
        expect(blocks_delete).not.toHaveBeenCalled();
        document.body.replaceChildren();

        const alone = mountPanel({}, blockedList);
        await openMenu(alone);
        choose(alone, "Unblock user");
        await settle();
        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(viewerBlock);
        expect(blocks_for).not.toHaveBeenCalled();
    });

    it("passes share, edit and delete on to the page", async () => {
        currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: AUTHOR } as never);
        const onchange = vi.fn();
        const target = mountPanel({ onchange });
        await openMenu(target);
        choose(target, "Edit");
        await settle();

        expect(onchange).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ value: "edit" }));
    });
});
