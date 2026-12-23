import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import type { FeedItem } from "#lib/models/feed.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete } from "#lib/stores/block_store.ts";
import { closeReport } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import ReportHost from "../report/report_host.svelte";
import FeedCard from "./feed_card.svelte";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: { params: {}, data: {}, url: new URL("https://wanderer.test/") },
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
}));

const AUTHOR = "bbbbbbbbbbbbbbb";
const VIEWER = "vvvvvvvvvvvvvvv";

function feedItem(overrides: Record<string, unknown> = {}, type: "trail" | "list" = "trail"): FeedItem {
    return {
        id: "rrrrrrrrrrrrrrr",
        actor: AUTHOR,
        item: "ttttttttttttttt",
        type,
        created: "2026-12-01 10:00:00.000Z",
        expand: {
            item: {
                id: "ttttttttttttttt",
                name: "Ridge walk",
                author: AUTHOR,
                iri: "https://wanderer.test/api/v1/trail/ttttttttttttttt",
                gpx: "ridge.gpx",
                public: true,
                description: "",
                photos: [],
                distance: 1000,
                duration: 600,
                elevation_gain: 10,
                elevation_loss: 10,
                expand: { author: { id: AUTHOR, preferred_username: "bob", domain: "wanderer.test" } },
                ...overrides,
            },
        },
    } as unknown as FeedItem;
}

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

function mountCard(props: Record<string, unknown> = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(
        mount(FeedCard, { target, props: { feedItem: feedItem(), ...props } }),
        mount(ReportHost, { target }),
    );
    flushSync();
    return target;
}

const trigger = (target: HTMLElement) =>
    target.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]');
const menuTexts = (target: HTMLElement) =>
    [...target.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());

async function openMenu(target: HTMLElement) {
    trigger(target)!.click();
    await settle();
}

function choose(target: HTMLElement, name: string) {
    [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === name)!.click();
}

async function confirmBlock() {
    await settle();
    [...document.querySelectorAll<HTMLButtonElement>("dialog[open] button")]
        .find((b) => b.textContent?.trim() === "Block user")!
        .click();
    await settleBlock();
}

describe("the card", () => {
    it("carries the id of its feed row and marks the link to its trail", () => {
        const target = mountCard();

        const card = target.querySelector<HTMLElement>("[data-feed-item]")!;
        expect(card.dataset.feedItem).toBe("rrrrrrrrrrrrrrr");
        const links = card.querySelectorAll("[data-feed-link]");
        expect(links).toHaveLength(1);
        expect(links[0].getAttribute("href")).toBe("/trail/view/@bob@wanderer.test/ttttttttttttttt");
    });

    it("has a translated trigger that is 40px high and follows the menu with aria-expanded", async () => {
        const target = mountCard();
        const button = trigger(target)!;

        expect(button.classList.contains("h-10!")).toBe(true);
        expect(button.getAttribute("aria-haspopup")).toBe("menu");
        expect(button.getAttribute("aria-expanded")).toBe("false");
        button.click();
        await settle();
        expect(button.getAttribute("aria-expanded")).toBe("true");
    });

    it("gives a list card no menu", () => {
        const target = mountCard({
            feedItem: feedItem({ trails: [], iri: "https://wanderer.test/api/v1/list/ttttttttttttttt" }, "list"),
        });

        expect(trigger(target)).toBeNull();
        expect(target.querySelector("button")).toBeNull();
    });
});

describe("the menu of somebody else's trail", () => {
    it("ends with Report trail and Block user", async () => {
        const target = mountCard();
        await openMenu(target);

        expect(menuTexts(target).slice(-2)).toEqual(["Report trail", "Block user"]);
    });

    it("hands the block and the id of the feed row to onblocked, without a toast", async () => {
        const onblocked = vi.fn();
        const target = mountCard({ onblocked });
        await openMenu(target);
        choose(target, "Block user");
        await confirmBlock();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(AUTHOR);
        expect(onblocked).toHaveBeenCalledExactlyOnceWith(block, "rrrrrrrrrrrrrrr");
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("confirms with the toast when the page takes no care of the block", async () => {
        const target = mountCard();
        await openMenu(target);
        choose(target, "Block user");
        await confirmBlock();

        expect(show_toast).toHaveBeenCalledOnce();
        expect(vi.mocked(show_toast).mock.calls[0][0].text).toContain("@bob@wanderer.test");
    });

    it("offers Unblock user while the item carries the viewer's block and runs onunblock", async () => {
        const onunblock = vi.fn();
        const target = mountCard({
            feedItem: feedItem({ viewer_block: { id: "kkkkkkkkkkkkkkk", created: "2026-12-01 10:00:00.000Z" } }),
            onunblock,
        });
        await openMenu(target);

        expect(menuTexts(target).slice(-2)).toEqual(["Report trail", "Unblock user"]);
        choose(target, "Unblock user");
        await settle();

        expect(onunblock).toHaveBeenCalledOnce();
        expect(blocks_delete).not.toHaveBeenCalled();
    });

    it("deletes the block of the item when no onunblock is given", async () => {
        const target = mountCard({
            feedItem: feedItem({ viewer_block: { id: "kkkkkkkkkkkkkkk", created: "2026-12-01 10:00:00.000Z" } }),
        });
        await openMenu(target);
        choose(target, "Unblock user");
        await settle();

        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ id: "kkkkkkkkkkkkkkk" }));
    });

    it("offers neither entry on the viewer's own trail", async () => {
        currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: AUTHOR } as never);
        const target = mountCard();
        await openMenu(target);

        expect(menuTexts(target)).not.toContain("Report trail");
        expect(menuTexts(target)).not.toContain("Block user");
    });
});
