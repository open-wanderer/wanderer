import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { get } from "svelte/store";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import type { Comment } from "#lib/models/comment.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import type { Trail } from "#lib/models/trail.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { comments, comments_index } from "#lib/stores/comment_store.ts";
import { closeReport } from "#lib/stores/report_dialog_store.svelte.ts";
import { summit_logs_index, summitLogs } from "#lib/stores/summit_log_store.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import ReportHost from "../report/report_host.svelte";
import TrailInfoPanel from "./trail_info_panel.svelte";

// Tabs builds its indicator from a media query when the module loads.
vi.hoisted(() => {
    window.matchMedia = ((query: string) => ({
        matches: false,
        media: query,
        addEventListener: () => {},
        removeEventListener: () => {},
        addListener: () => {},
        removeListener: () => {},
        dispatchEvent: () => false,
        onchange: null,
    })) as unknown as typeof window.matchMedia;
});

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: {
        params: {},
        url: new URL("https://wanderer.test/trail/view/@zoe@wanderer.test/ttttttttttttttt"),
        data: { settings: { unit: "metric" } },
    },
}));
vi.mock("$app/env", () => ({ browser: true }));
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
vi.mock("#lib/stores/comment_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/comment_store.ts")>()),
    comments_index: vi.fn(),
}));
vi.mock("#lib/stores/summit_log_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/summit_log_store.ts")>()),
    summit_logs_index: vi.fn(),
}));
vi.mock("#lib/stores/theme_store.ts", async () => {
    const { writable } = await import("svelte/store");
    return { theme: writable("light") };
});
vi.mock("#lib/stores/trail_store.ts", () => ({
    trails_update: vi.fn(),
    trails_update_metadata: vi.fn(),
    trails_show: vi.fn(),
    fetchGPX: vi.fn(),
}));
// Parts of the panel that load maps, editors or other data and have nothing to do with threads.
vi.mock("./map_with_elevation_maplibre.svelte", () => ({ default: () => {} }));
vi.mock("./trail_timeline.svelte", () => ({ default: () => {} }));
vi.mock("./like_button.svelte", () => ({ default: () => {} }));
vi.mock("../photo/photo_gallery.svelte", () => ({ default: () => {} }));
vi.mock("../base/editor.svelte", () => ({ default: () => {} }));
vi.mock("../base/combobox.svelte", () => ({ default: () => {} }));
vi.mock("../share_info.svelte", () => ({ default: () => {} }));
vi.mock("../summit_log/summit_log_modal.svelte", () => ({ default: () => {} }));
vi.mock("../list/list_search_modal.svelte", () => ({ default: () => {} }));
vi.mock("./trail_export_modal.svelte", () => ({ default: () => {} }));
vi.mock("./trail_bulk_edit_modal.svelte", () => ({ default: () => {} }));
vi.mock("./trail_send_modal.svelte", () => ({ default: () => {} }));
vi.mock("./trail_share_modal.svelte", () => ({ default: () => {} }));
vi.mock("./trail_duplicate_modal.svelte", () => ({ default: () => {} }));
vi.mock("./trail_merge_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_merge_dialog.svelte", () => ({ default: () => {} }));
vi.mock("maplibre-gl", () => ({}));

const VIEWER = "vvvvvvvvvvvvvvv";
const ZOE = "zzzzzzzzzzzzzzz";
const BOB = "bbbbbbbbbbbbbbb";
const CAT = "ccccccccccccccc";
const DAN = "ddddddddddddddd";
const names: Record<string, string> = { [VIEWER]: "me", [ZOE]: "zoe", [BOB]: "bob", [CAT]: "cat", [DAN]: "dan" };

const trail = {
    id: "ttttttttttttttt",
    name: "Ridge walk",
    description: "",
    author: ZOE,
    iri: "https://wanderer.test/api/v1/trail/ttttttttttttttt",
    photos: [],
    public: true,
    expand: { author: { id: ZOE, preferred_username: "zoe" } },
} as unknown as Trail;

function comment(id: string, author: string): Comment {
    return {
        id,
        author,
        trail: trail.id,
        text: `<p>${id} by ${names[author]}</p>`,
        created: "2026-12-01T10:00:00Z",
        updated: "2026-12-01T10:00:00Z",
        iri: `https://wanderer.test/api/v1/comment/${id}`,
        expand: { author: { id: author, preferred_username: names[author], icon: "" } },
    } as unknown as Comment;
}

function summit(id: string, author: string): SummitLog {
    return {
        id,
        author,
        date: "2026-03-01",
        photos: [],
        distance: 1000,
        iri: `https://wanderer.test/api/v1/summit-log/${id}`,
        expand: { author: { id: author, preferred_username: names[author], is_local: true, domain: "wanderer.test" } },
    } as unknown as SummitLog;
}

// A stand-in for the server: what it holds, and who the viewer has blocked.
const server = { comments: [] as Comment[], logs: [] as SummitLog[], blocked: new Set<string>() };

function installServer() {
    vi.mocked(blocks_create).mockImplementation(async (actorId: string) => {
        server.blocked.add(actorId);
        return { id: `k${actorId}`, blocker: VIEWER, blocked: actorId } as Block;
    });
    vi.mocked(comments_index).mockImplementation(async () => {
        const list = server.comments.filter((c) => !server.blocked.has(c.author));
        comments.set(list);
        return list;
    });
    vi.mocked(summit_logs_index).mockImplementation((async () => {
        const list = server.logs.filter((l) => !server.blocked.has(l.author));
        summitLogs.set(list);
        return { items: list };
    }) as never);
}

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
    currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: VIEWER, username: "me" } as never);
    server.comments = [];
    server.logs = [];
    server.blocked = new Set();
    comments.set([]);
    summitLogs.set([]);
    installServer();
});

afterEach(async () => {
    // Whatever happened, focus is somewhere the reader can continue from.
    expect(document.activeElement).not.toBe(document.body);
    closeReport();
    closeBlockDialog();
    blockDialog.pendingActorId = null;
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.clearAllMocks();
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

async function mountPanel(props: Record<string, unknown> = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(
        mount(TrailInfoPanel, {
            target,
            props: { initTrail: trail, handle: "@zoe@wanderer.test", mode: "overview", ...props },
        }),
        mount(ReportHost, { target }),
    );
    flushSync();
    await settle();
    return target;
}

const commentIds = (target: HTMLElement) =>
    [...target.querySelectorAll<HTMLElement>("[data-comment-id]")].map((card) => card.dataset.commentId);
const logIds = (target: HTMLElement) => [...target.querySelectorAll<HTMLElement>("[data-log-id]")].map((row) => row.dataset.logId);
const comment$ = (target: HTMLElement, id: string) => target.querySelector<HTMLElement>(`[data-comment-id="${id}"]`)!;
const log$ = (target: HTMLElement, id: string) => target.querySelector<HTMLElement>(`[data-log-id="${id}"]`)!;
const trigger = (row: HTMLElement) => row.querySelector<HTMLButtonElement>('button[aria-haspopup="menu"]')!;
const tabButton = (target: HTMLElement, name: string) =>
    [...target.querySelectorAll<HTMLButtonElement>("#tabs button.tab")].find((b) => b.textContent?.trim() === name)!;
const skeletons = (target: HTMLElement) => target.querySelectorAll(".skeleton-notification-card, .animate-pulse");

async function blockFrom(row: HTMLElement, name = "Block user") {
    trigger(row).click();
    await settle();
    [...row.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === name)!.click();
    await settle();
    [...document.querySelectorAll<HTMLButtonElement>("dialog[open] button")]
        .find((b) => b.textContent?.trim() === "Block user")!
        .click();
}

function successToasts() {
    return vi.mocked(show_toast).mock.calls.filter(([toast]) => toast.type === "success");
}

function errorToasts() {
    return vi.mocked(show_toast).mock.calls.filter(([toast]) => toast.type === "error");
}

describe("comments after a block", () => {
    beforeEach(() => {
        server.comments = [
            comment("cm1", BOB),
            comment("cm2", CAT),
            comment("cm3", BOB),
            comment("cm4", BOB),
            comment("cm5", DAN),
        ];
    });

    it("removes every comment of the blocked person, keeps the order, names the handle once and focuses the next menu", async () => {
        const target = await mountPanel({ activeTab: 2 });
        expect(commentIds(target)).toEqual(["cm1", "cm2", "cm3", "cm4", "cm5"]);

        await blockFrom(comment$(target, "cm3"));
        await settleBlock();

        expect(commentIds(target)).toEqual(["cm2", "cm5"]);
        expect(successToasts()).toHaveLength(1);
        expect(successToasts()[0][0].text).toContain("@bob@wanderer.test");
        expect(errorToasts()).toHaveLength(0);
        expect(document.activeElement).toBe(trigger(comment$(target, "cm5")));
        expect(document.activeElement).not.toBe(document.body);
    });

    it("focuses the author link when the next comment is the viewer's own", async () => {
        server.comments = [comment("cm1", BOB), comment("cm2", VIEWER), comment("cm3", DAN)];
        const target = await mountPanel({ activeTab: 2 });

        await blockFrom(comment$(target, "cm1"));
        await settleBlock();

        expect(commentIds(target)).toEqual(["cm2", "cm3"]);
        const links = comment$(target, "cm2").querySelectorAll("a[href^='/profile/']");
        expect(document.activeElement).toBe(links[links.length - 1]);
    });

    it("focuses the previous comment when the last one went", async () => {
        const target = await mountPanel({ activeTab: 2 });

        await blockFrom(comment$(target, "cm5"));
        await settleBlock();

        expect(commentIds(target)).toEqual(["cm1", "cm2", "cm3", "cm4"]);
        expect(document.activeElement).toBe(trigger(comment$(target, "cm4")));
    });

    it("shows the empty state and focuses the Comments tab when nothing is left", async () => {
        server.comments = [comment("cm1", BOB)];
        const target = await mountPanel({ activeTab: 2 });

        await blockFrom(comment$(target, "cm1"));
        await settleBlock();

        expect(commentIds(target)).toEqual([]);
        expect(target.querySelector("img[alt^='Empty State']")).not.toBeNull();
        expect(document.activeElement).toBe(tabButton(target, "Comments"));
    });

    it("keeps the old rows and shows no skeleton while the reload runs, and toasts after the dialog closed", async () => {
        const target = await mountPanel({ activeTab: 2 });
        let answer!: () => void;
        vi.mocked(comments_index).mockImplementationOnce(
            () =>
                new Promise((resolve) => {
                    answer = () => {
                        const list = server.comments.filter((c) => !server.blocked.has(c.author));
                        comments.set(list);
                        resolve(list);
                    };
                }),
        );

        await blockFrom(comment$(target, "cm3"));
        await vi.waitFor(() => expect(blocks_create).toHaveBeenCalled());
        await settle();

        expect(commentIds(target)).toEqual(["cm1", "cm2", "cm3", "cm4", "cm5"]);
        expect(skeletons(target)).toHaveLength(0);
        expect(document.querySelector("dialog[open]")).toBeNull();
        expect(show_toast).not.toHaveBeenCalled();

        answer();
        await settle();
        expect(commentIds(target)).toEqual(["cm2", "cm5"]);
        expect(successToasts()).toHaveLength(1);
    });

    it("removes the rows locally, still toasts and shows no error when the reload fails", async () => {
        server.logs = [summit("lg1", BOB), summit("lg2", DAN)];
        const target = await mountPanel({ activeTab: 2 });
        summitLogs.set(server.logs);
        vi.mocked(comments_index).mockRejectedValueOnce(new Error("offline"));

        await blockFrom(comment$(target, "cm3"));
        await settleBlock();

        expect(commentIds(target)).toEqual(["cm2", "cm5"]);
        expect(get(comments).map((c) => c.id)).toEqual(["cm2", "cm5"]);
        expect(get(summitLogs).map((l) => l.id)).toEqual(["lg2"]);
        expect(successToasts()).toHaveLength(1);
        expect(errorToasts()).toHaveLength(0);
        expect(document.activeElement).not.toBe(document.body);
    });

    it("removes the loaded summit logs of the blocked person too", async () => {
        server.logs = [summit("lg1", BOB), summit("lg2", DAN)];
        const target = await mountPanel({ activeTab: 2 });
        summitLogs.set(server.logs);

        await blockFrom(comment$(target, "cm1"));
        await settleBlock();

        expect(get(summitLogs).map((l) => l.id)).toEqual(["lg2"]);
    });

    it("leaves everything to the page when it takes care of the block", async () => {
        // The page's own step puts focus where its notice would be.
        const onblocked = vi.fn(async () => {
            document.querySelector<HTMLElement>("#tabs button.tab")!.focus();
            return true;
        });
        const target = await mountPanel({ activeTab: 2, onblocked });
        vi.mocked(comments_index).mockClear();

        await blockFrom(comment$(target, "cm3"));
        await settleBlock();

        expect(onblocked).toHaveBeenCalledOnce();
        expect(comments_index).not.toHaveBeenCalled();
        expect(commentIds(target)).toEqual(["cm1", "cm2", "cm3", "cm4", "cm5"]);
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("unblocks the author of a blocked comment by the block the comment carries", async () => {
        const onunblock = vi.fn();
        const viewerBlock = { id: "kkkkkkkkkkkkkkk", created: "2026-12-01 10:00:00.000Z" };
        vi.mocked(blocks_delete).mockResolvedValue(undefined as never);
        server.comments = [{ ...comment("cm1", BOB), viewer_block: viewerBlock } as Comment, comment("cm2", CAT)];
        const target = await mountPanel({ activeTab: 2, onunblock });

        const row = comment$(target, "cm1");
        trigger(row).click();
        await settle();
        const items = [...row.querySelectorAll<HTMLElement>('[role="menuitem"]')];
        expect(items.map((item) => item.textContent?.trim())).toEqual(["Report comment", "Unblock user"]);
        items.find((item) => item.textContent?.trim() === "Unblock user")!.click();
        await settle();

        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(viewerBlock);
        expect(blocks_for).not.toHaveBeenCalled();
        expect(onunblock).not.toHaveBeenCalled();

        const other = comment$(target, "cm2");
        trigger(other).click();
        await settle();
        expect([...other.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim())).toEqual([
            "Report comment",
            "Block user",
        ]);
    });

    it("hands the unblock of a comment by the trail author to the page", async () => {
        const onunblock = vi.fn();
        server.comments = [
            { ...comment("cm1", ZOE), viewer_block: { id: "kkkkkkkkkkkkkkk", created: "2026-12-01 10:00:00.000Z" } } as Comment,
        ];
        const target = await mountPanel({ activeTab: 2, showBlocked: ZOE, onunblock });
        const row = comment$(target, "cm1");

        trigger(row).click();
        await settle();
        [...row.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === "Unblock user")!.click();
        await settle();

        expect(onunblock).toHaveBeenCalledOnce();
        expect(blocks_delete).not.toHaveBeenCalled();
    });
});

describe("summit logs after a block", () => {
    beforeEach(() => {
        server.logs = [summit("lg1", BOB), summit("lg2", CAT), summit("lg3", BOB), summit("lg4", DAN)];
    });

    it("removes every log of the blocked person, keeps the order and focuses the next menu", async () => {
        const target = await mountPanel({ activeTab: 0 });
        expect(logIds(target)).toEqual(["lg1", "lg2", "lg3", "lg4"]);

        await blockFrom(log$(target, "lg1"));
        await settleBlock();

        expect(logIds(target)).toEqual(["lg2", "lg4"]);
        expect(successToasts()).toHaveLength(1);
        expect(successToasts()[0][0].text).toContain("@bob@wanderer.test");
        expect(document.activeElement).toBe(trigger(log$(target, "lg2")));
    });

    it("focuses the previous row when the last one went", async () => {
        const target = await mountPanel({ activeTab: 0 });

        await blockFrom(log$(target, "lg4"));
        await settleBlock();

        expect(logIds(target)).toEqual(["lg1", "lg2", "lg3"]);
        expect(document.activeElement).toBe(trigger(log$(target, "lg3")));
    });

    it("focuses the Summit book tab when the table is empty afterwards", async () => {
        server.logs = [summit("lg1", BOB)];
        const target = await mountPanel({ activeTab: 0 });

        await blockFrom(log$(target, "lg1"));
        await settleBlock();

        expect(logIds(target)).toEqual([]);
        expect(target.textContent).toContain("No data");
        expect(document.activeElement).toBe(tabButton(target, messages["summit-book"]));
    });

    it("removes the loaded comments of the blocked person too", async () => {
        server.comments = [comment("cm1", BOB), comment("cm2", DAN)];
        const target = await mountPanel({ activeTab: 0 });
        comments.set(server.comments);

        await blockFrom(log$(target, "lg1"));
        await settleBlock();

        expect(get(comments).map((c) => c.id)).toEqual(["cm2"]);
    });

    it("removes the rows locally when the reload fails", async () => {
        const target = await mountPanel({ activeTab: 0 });
        vi.mocked(summit_logs_index).mockRejectedValueOnce(new Error("offline") as never);

        await blockFrom(log$(target, "lg3"));
        await settleBlock();

        expect(logIds(target)).toEqual(["lg2", "lg4"]);
        expect(successToasts()).toHaveLength(1);
        expect(errorToasts()).toHaveLength(0);
        expect(document.activeElement).toBe(trigger(log$(target, "lg4")));
    });

    it("unblocks the author of a blocked log by the block the log carries and leaves the page step to the trail author", async () => {
        const onunblock = vi.fn();
        const viewerBlock = { id: "kkkkkkkkkkkkkkk", created: "2026-12-01 10:00:00.000Z" };
        vi.mocked(blocks_delete).mockResolvedValue(undefined as never);
        server.logs = [
            { ...summit("lg1", BOB), viewer_block: viewerBlock } as SummitLog,
            { ...summit("lg2", ZOE), viewer_block: { id: "kkkkkkkkkkkkkk2", created: "2026-12-01 10:00:00.000Z" } } as SummitLog,
        ];
        const target = await mountPanel({ activeTab: 0, onunblock });

        for (const id of ["lg1", "lg2"]) {
            const row = log$(target, id);
            trigger(row).click();
            await settle();
            [...row.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === "Unblock user")!.click();
            await settle();
        }

        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(viewerBlock);
        expect(blocks_for).not.toHaveBeenCalled();
        expect(onunblock).toHaveBeenCalledOnce();
    });
});

describe("the trail menu without a page that takes the block", () => {
    it("confirms with the toast and keeps focus inside the panel", async () => {
        server.comments = [comment("cm1", DAN)];
        const target = await mountPanel({ activeTab: 2 });
        const menu = target.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]')!;

        menu.click();
        await settle();
        [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === "Block user")!.click();
        await settle();
        [...document.querySelectorAll<HTMLButtonElement>("dialog[open] button")]
            .find((b) => b.textContent?.trim() === "Block user")!
            .click();
        await settleBlock();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(ZOE);
        expect(successToasts()).toHaveLength(1);
        expect(document.activeElement).not.toBe(document.body);
    });

    it("offers Unblock user from the viewer_block of the trail record and deletes that block", async () => {
        const viewerBlock = { id: "kkkkkkkkkkkkkkk", created: "2026-12-01 10:00:00.000Z" };
        vi.mocked(blocks_delete).mockResolvedValue(undefined as never);
        const target = await mountPanel({ activeTab: 2, initTrail: { ...trail, viewer_block: viewerBlock } });
        const menu = target.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]')!;

        menu.click();
        await settle();
        const texts = [...target.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());
        expect(texts).toContain("Unblock user");
        expect(texts).not.toContain("Block user");
        [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === "Unblock user")!.click();
        await settle();

        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(viewerBlock);
        expect(blocks_for).not.toHaveBeenCalled();
    });

    it("offers Block user for a trail record without viewer_block", async () => {
        const target = await mountPanel({ activeTab: 2 });
        const menu = target.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]')!;

        menu.click();
        await settle();
        const texts = [...target.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());

        expect(texts).toContain("Block user");
        expect(texts).not.toContain("Unblock user");
    });
});
