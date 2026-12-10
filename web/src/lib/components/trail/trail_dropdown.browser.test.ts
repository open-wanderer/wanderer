import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import type { Trail } from "#lib/models/trail.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import ReportHost from "../report/report_host.svelte";
import TrailDropdown from "./trail_dropdown.svelte";
import ToggleHarness from "./trail_dropdown_toggle_harness.svelte";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: { params: {}, url: new URL("https://wanderer.test/trail/view/@bob@wanderer.test/ttttttttttttttt") },
}));
vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "http://backend.example",
    PUBLIC_PRIVATE_INSTANCE: undefined,
    PUBLIC_DISABLE_SIGNUP: undefined,
    PUBLIC_MAP_MAX_POLYLINES: undefined,
}));
// The menu mounts these dialogs although the tests never open them.
vi.mock("../list/list_search_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_export_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_bulk_edit_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_send_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_share_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_duplicate_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_merge_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_merge_dialog.svelte", () => ({ default: () => {} }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/block_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/block_store.ts")>()),
    blocks_create: vi.fn(),
    blocks_delete: vi.fn(),
    blocks_for: vi.fn(),
}));

const AUTHOR = "bbbbbbbbbbbbbbb";
const VIEWER = "vvvvvvvvvvvvvvv";

const trail = {
    id: "ttttttttttttttt",
    name: "Ridge walk",
    author: AUTHOR,
    iri: "https://wanderer.test/api/v1/trail/ttttttttttttttt",
    gpx: "ridge.gpx",
    public: true,
    expand: { author: { id: AUTHOR, preferred_username: "bob" } },
} as unknown as Trail;
const second = { ...trail, id: "uuuuuuuuuuuuuuu" } as Trail;
const block = { id: "kkkkkkkkkkkkkkk", blocker: VIEWER, blocked: AUTHOR } as Block;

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
    vi.mocked(blocks_create).mockResolvedValue(block);
    vi.mocked(blocks_for).mockResolvedValue(block);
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

function mountMenu(props: Record<string, unknown> = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(
        mount(TrailDropdown, {
            target,
            props: { mode: "overview", trails: new Set([trail]), ...props },
        }),
        mount(ReportHost, { target }),
    );
    flushSync();
    return target;
}

const trigger = (target: HTMLElement) =>
    target.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]')!;
const items = (target: HTMLElement) => [...target.querySelectorAll<HTMLElement>('[role="menuitem"], [role="separator"]')];
const menuTexts = (target: HTMLElement) =>
    [...target.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());

async function openMenu(target: HTMLElement) {
    trigger(target).click();
    await settle();
}

function choose(target: HTMLElement, name: string) {
    [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === name)!.click();
}

describe("the entries for the author", () => {
    it("ends with Report trail and Block user after a separator", async () => {
        const target = mountMenu();
        await openMenu(target);

        const all = items(target);
        const texts = menuTexts(target);
        expect(texts.slice(-2)).toEqual(["Report trail", "Block user"]);
        expect(all.at(-3)?.getAttribute("role")).toBe("separator");
    });

    it("offers Report trail and Unblock user while the author is blocked", async () => {
        const target = mountMenu({ authorBlocked: true });
        await openMenu(target);

        expect(menuTexts(target).slice(-2)).toEqual(["Report trail", "Unblock user"]);
        expect(menuTexts(target)).not.toContain("Block user");
    });

    it("comes before the Delete group for somebody who may edit but did not write the trail", async () => {
        const shared = {
            ...trail,
            expand: {
                ...trail.expand,
                trail_share_via_trail: [{ permission: "edit", actor: VIEWER }],
            },
        } as unknown as Trail;
        const target = mountMenu({ trails: new Set([shared]) });
        await openMenu(target);

        const texts = menuTexts(target);
        expect(texts.slice(-2)).toEqual(["Report trail", "Block user"]);
        expect(texts).not.toContain("Delete");
    });

    it("keeps Delete last for the author's own trail and offers neither entry", async () => {
        currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: AUTHOR } as never);
        const target = mountMenu();
        await openMenu(target);

        const texts = menuTexts(target);
        expect(texts.at(-1)).toBe("Delete");
        expect(texts).not.toContain("Report trail");
        expect(texts).not.toContain("Block user");
        expect(texts).not.toContain("Unblock user");
    });

    it("offers neither entry to a signed-out visitor", async () => {
        currentUser.set(null as never);
        const target = mountMenu();
        await openMenu(target);

        expect(menuTexts(target).length).toBeGreaterThan(0);
        expect(menuTexts(target)).not.toContain("Report trail");
        expect(menuTexts(target)).not.toContain("Block user");
    });

    it("offers neither entry in the multi-select menu, with one or two trails", async () => {
        for (const trails of [new Set([trail]), new Set([trail, second])]) {
            const target = mountMenu({ mode: "multi-select", trails });
            const button = target.querySelector<HTMLButtonElement>('button[aria-label="Open dropdown"]')!;
            button.click();
            await settle();

            expect(menuTexts(target).length).toBeGreaterThan(0);
            expect(menuTexts(target)).not.toContain("Report trail");
            expect(menuTexts(target)).not.toContain("Block user");
            button.click();
            await settle();
        }
    });
});

describe("the trigger", () => {
    it("is named by the translated label and follows the menu with aria-expanded", async () => {
        const target = mountMenu();
        const button = trigger(target);

        expect(button.getAttribute("aria-haspopup")).toBe("menu");
        expect(button.getAttribute("aria-expanded")).toBe("false");
        button.click();
        await settle();
        expect(button.getAttribute("aria-expanded")).toBe("true");
        button.click();
        await settle();
        expect(button.getAttribute("aria-expanded")).toBe("false");
    });

    it("hands isOpen to a custom trigger", async () => {
        const target = document.createElement("div");
        document.body.append(target);
        mounted.push(mount(ToggleHarness, { target, props: { trails: new Set([trail]) } }));
        flushSync();
        const button = target.querySelector<HTMLButtonElement>("[data-custom]")!;

        expect(button.getAttribute("aria-expanded")).toBe("false");
        button.click();
        await settle();
        expect(button.getAttribute("aria-expanded")).toBe("true");
    });
});

describe("Block user", () => {
    it("asks in the shared dialog with the handle and hands the block row to onBlocked", async () => {
        const onBlocked = vi.fn();
        const target = mountMenu({ onBlocked });
        await openMenu(target);
        choose(target, "Block user");
        await settle();

        const dialog = document.querySelector<HTMLDialogElement>("dialog[open]")!;
        expect(dialog.querySelector("h3")?.textContent?.trim()).toBe("Block @bob@wanderer.test?");
        [...dialog.querySelectorAll<HTMLButtonElement>("button")].find((b) => b.textContent?.trim() === "Block user")!.click();
        await settleBlock();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(AUTHOR);
        expect(onBlocked).toHaveBeenCalledExactlyOnceWith(block);
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("confirms with the toast when nobody takes care of the block", async () => {
        const target = mountMenu();
        await openMenu(target);
        choose(target, "Block user");
        await settle();

        [...document.querySelectorAll<HTMLButtonElement>("dialog[open] button")]
            .find((b) => b.textContent?.trim() === "Block user")!
            .click();
        await settleBlock();

        expect(show_toast).toHaveBeenCalledOnce();
        expect(vi.mocked(show_toast).mock.calls[0][0].text).toContain("@bob@wanderer.test");
    });
});

describe("Unblock user", () => {
    it("runs onUnblock when the page gave one", async () => {
        const onUnblock = vi.fn();
        const target = mountMenu({ authorBlocked: true, onUnblock });
        await openMenu(target);
        choose(target, "Unblock user");
        await settle();

        expect(onUnblock).toHaveBeenCalledOnce();
        expect(blocks_delete).not.toHaveBeenCalled();
    });

    it("removes the block itself when the page gave nothing", async () => {
        const target = mountMenu({ authorBlocked: true });
        await openMenu(target);
        choose(target, "Unblock user");
        await settle();

        expect(blocks_for).toHaveBeenCalledExactlyOnceWith(AUTHOR);
        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(block);
        expect(show_toast).toHaveBeenCalledOnce();
    });
});

describe("Report trail", () => {
    it("passes the blocked state and the page's step on to the report dialog", async () => {
        const onBlocked = vi.fn();
        const target = mountMenu({ authorBlocked: true, onBlocked });
        await openMenu(target);
        choose(target, "Report trail");
        await settle();

        expect(reportDialog.target).toMatchObject({
            kind: "trail",
            id: trail.id,
            acct: "@bob@wanderer.test",
            authorId: AUTHOR,
            authorBlocked: true,
            onblocked: onBlocked,
        });
    });

    it("passes an unblocked author as not blocked", async () => {
        const target = mountMenu();
        await openMenu(target);
        choose(target, "Report trail");
        await settle();

        expect(reportDialog.target?.authorBlocked).toBe(false);
    });
});
