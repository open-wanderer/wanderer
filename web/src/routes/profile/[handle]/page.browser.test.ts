import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block, ViewerBlock } from "#lib/models/block.ts";
import type { FeedItem } from "#lib/models/feed.ts";
import type { Trail } from "#lib/models/trail.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { profile_feed_index, profile_lists_index } from "#lib/stores/profile_store.ts";
import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { trails_show } from "#lib/stores/trail_store.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import { showBlockedNotice } from "#lib/util/block_util.ts";
import { unblockFromProfileTab } from "#lib/util/profile_blocked.ts";
import { goto } from "$app/navigation";
import ReportHost from "#lib/components/report/report_host.svelte";
import Page from "./+page.svelte";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: { params: { handle: "@eve@remote.example" }, data: {}, url: new URL("https://wanderer.test/profile/@eve@remote.example") },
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
vi.mock("#lib/stores/profile_store.ts", () => ({ profile_feed_index: vi.fn(), profile_lists_index: vi.fn() }));
vi.mock("#lib/stores/trail_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/trail_store.ts")>()),
    trails_show: vi.fn(),
}));
vi.mock("#lib/util/block_util.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/util/block_util.ts")>()),
    showBlockedNotice: vi.fn(),
}));
vi.mock("#lib/util/profile_blocked.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/util/profile_blocked.ts")>()),
    unblockFromProfileTab: vi.fn(),
}));
// The menu mounts these dialogs although the tests never open them.
vi.mock("#lib/components/list/list_search_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_export_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_bulk_edit_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_send_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_share_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_duplicate_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_merge_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_merge_dialog.svelte", () => ({ default: () => {} }));

const VIEWER = "vvvvvvvvvvvvvvv";
// The actor row of the profile on this server, and what the other server calls the same person.
const ACTOR = "aaaaaaaaaaaaaaa";
const REMOTE_AUTHOR = "rrrrrrrrrrrrrrr";

function feedRow(id: string, item: string, authorId: string, iriHost: string): FeedItem {
    return {
        id,
        actor: authorId,
        item,
        type: "trail",
        created: "2026-12-01 10:00:00.000Z",
        expand: {
            item: {
                id: item,
                name: `Trail ${item}`,
                author: authorId,
                iri: `https://${iriHost}/api/v1/trail/${item}`,
                public: true,
                description: "",
                photos: [],
                distance: 1000,
                duration: 600,
                elevation_gain: 10,
                elevation_loss: 10,
                expand: { author: { id: authorId, preferred_username: "eve", domain: iriHost } },
            },
        },
    } as unknown as FeedItem;
}

function feedOf(items: FeedItem[]) {
    return { items, page: 1, perPage: 10, totalItems: items.length, totalPages: 1 };
}

function pageData(overrides: Record<string, unknown> = {}, isLocal = true) {
    const host = isLocal ? "wanderer.test" : "remote.example";
    return {
        profile: {
            id: ACTOR,
            acct: isLocal ? "@eve@wanderer.test" : "@eve@remote.example",
            username: "Eve",
            preferredUsername: "eve",
            bio: "",
        },
        actor: { id: ACTOR, is_local: isLocal },
        isOwnProfile: false,
        block: null as ViewerBlock | null,
        lists: [],
        // The other server's answer holds that server's author id and trail id.
        feed: feedOf([feedRow("f1", "remoteitem00001", isLocal ? ACTOR : REMOTE_AUTHOR, host)]),
        ...overrides,
    };
}

const row = { id: "kkkkkkkkkkkkkkk", blocker: VIEWER, blocked: ACTOR, created: "2026-12-01 10:00:00.000Z" } as Block;
const viewerBlock: ViewerBlock = { id: row.id!, created: row.created! };
const copy = {
    id: "localcopy00001",
    name: "Trail remoteitem00001",
    author: ACTOR,
    iri: "https://remote.example/api/v1/trail/remoteitem00001",
    public: true,
    expand: { author: { id: ACTOR, preferred_username: "eve" } },
} as unknown as Trail;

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
    vi.mocked(blocks_create).mockResolvedValue(row);
    vi.mocked(blocks_delete).mockResolvedValue(undefined as never);
    vi.mocked(trails_show).mockResolvedValue(copy);
    vi.mocked(showBlockedNotice).mockResolvedValue(undefined);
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
    for (let i = 0; i < 8; i++) await tick();
}

async function settleBlock() {
    await settle();
    await vi.waitFor(() => expect(blockDialog.pendingActorId).toBeNull());
    await settle();
}

function mountPage(data: ReturnType<typeof pageData>) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(Page, { target, props: { data } as never }), mount(ReportHost, { target }));
    flushSync();
    return target;
}

const trigger = (target: HTMLElement) =>
    target.querySelector<HTMLButtonElement>('[data-feed-item] button[aria-label="Open actions menu"]');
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

describe("the cards of a profile on this server", () => {
    it("report the item's own trail without a request of their own", async () => {
        const target = mountPage(pageData());
        await openMenu(target);

        expect(menuTexts(target).slice(-2)).toEqual(["Report trail", "Block user"]);
        choose(target, "Report trail");
        await settle();

        expect(trails_show).not.toHaveBeenCalled();
        expect(reportDialog.target).toMatchObject({
            kind: "trail",
            id: "remoteitem00001",
            acct: "@eve@wanderer.test",
            authorId: ACTOR,
        });
    });

    it("turn the profile into the notice after a block, without a toast", async () => {
        const target = mountPage(pageData());
        await openMenu(target);
        choose(target, "Block user");
        await confirmBlock();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(ACTOR);
        expect(showBlockedNotice).toHaveBeenCalledOnce();
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("offer neither entry on the viewer's own profile", async () => {
        currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: ACTOR } as never);
        const target = mountPage(pageData({ isOwnProfile: true }));
        await openMenu(target);

        expect(menuTexts(target)).not.toContain("Report trail");
        expect(menuTexts(target)).not.toContain("Block user");
    });
});

describe("the cards of a profile on another server", () => {
    it("report the trail that this server returns for the item, under the profile's handle", async () => {
        const target = mountPage(pageData({}, false));
        await openMenu(target);
        choose(target, "Report trail");
        await settle();

        expect(trails_show).toHaveBeenCalledExactlyOnceWith("remoteitem00001", "@eve@remote.example");
        expect(reportDialog.target).toMatchObject({
            kind: "trail",
            id: copy.id,
            acct: "@eve@remote.example",
            authorId: ACTOR,
        });
        expect(reportDialog.target?.id).not.toBe("remoteitem00001");
        expect(reportDialog.target?.authorId).not.toBe(REMOTE_AUTHOR);
    });

    it("block the profile's actor on this server, not the author id of the other server's answer", async () => {
        const target = mountPage(pageData({}, false));
        await openMenu(target);
        choose(target, "Block user");
        await settle();
        expect(document.querySelector("dialog[open] h3")?.textContent?.trim()).toBe("Block @eve@remote.example?");
        await confirmBlock();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(ACTOR);
        expect(showBlockedNotice).toHaveBeenCalledOnce();
    });

    it("tell the reader once when the trail cannot be loaded and open nothing", async () => {
        vi.mocked(trails_show).mockRejectedValue(new Error("gone"));
        const target = mountPage(pageData({}, false));
        await openMenu(target);
        choose(target, "Report trail");
        await settle();

        expect(show_toast).toHaveBeenCalledOnce();
        expect(reportDialog.target).toBeNull();
    });
});

describe("a revealed profile", () => {
    async function reveal(target: HTMLElement) {
        [...target.querySelectorAll<HTMLButtonElement>("button")]
            .find((b) => b.textContent?.trim() === "Show anyway")!
            .click();
        await settle();
    }

    beforeEach(() => {
        vi.mocked(profile_lists_index).mockResolvedValue({ items: [], page: 1, totalPages: 1, hits: [] } as never);
        const revealed = feedRow("f1", "remoteitem00001", ACTOR, "wanderer.test");
        revealed.expand.item.viewer_block = viewerBlock;
        vi.mocked(profile_feed_index).mockResolvedValue(feedOf([revealed]) as never);
    });

    it("offers Report trail and Unblock user and runs the profile's own unblock", async () => {
        const data = pageData({ block: viewerBlock });
        const target = mountPage(data);
        await reveal(target);

        expect(profile_feed_index).toHaveBeenCalledWith("@eve@remote.example", 1, 10, expect.anything(), { showBlocked: ACTOR });
        await openMenu(target);
        expect(menuTexts(target).slice(-2)).toEqual(["Report trail", "Unblock user"]);

        choose(target, "Unblock user");
        await settle();

        expect(unblockFromProfileTab).toHaveBeenCalledExactlyOnceWith(viewerBlock, "@eve@wanderer.test");
        expect(blocks_delete).not.toHaveBeenCalled();
        expect(blocks_for).not.toHaveBeenCalled();
    });

    it("still reports, and the report offers no block", async () => {
        const target = mountPage(pageData({ block: viewerBlock }));
        await reveal(target);
        await openMenu(target);
        choose(target, "Report trail");
        await settle();

        expect(reportDialog.target?.authorBlocked).toBe(true);
    });
});

describe("a click in the menu", () => {
    it("does not open the trail behind the card", async () => {
        const target = mountPage(pageData());
        await openMenu(target);
        target.querySelector<HTMLElement>('[role="menu"]')!.click();
        choose(target, "Report trail");
        await settle();

        expect(goto).not.toHaveBeenCalled();

        target.querySelector<HTMLElement>("[data-feed-link]")!.closest<HTMLElement>('[role="presentation"]')!.click();
        expect(goto).toHaveBeenCalledOnce();
    });
});
