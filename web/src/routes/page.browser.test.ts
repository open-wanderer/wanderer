import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import type { FeedItem } from "#lib/models/feed.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { feed_index } from "#lib/stores/feed_store.ts";
import { closeReport } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import ReportHost from "#lib/components/report/report_host.svelte";
import Page from "./+page.svelte";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: { params: {}, data: { user: { id: "uuuuuuuuuuuuuuu" } }, url: new URL("https://wanderer.test/") },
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
vi.mock("#lib/stores/search_store.ts", () => ({ searchActors: vi.fn(), searchMulti: vi.fn() }));
vi.mock("#lib/stores/block_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/block_store.ts")>()),
    blocks_create: vi.fn(),
    blocks_delete: vi.fn(),
    blocks_for: vi.fn(),
}));
vi.mock("#lib/components/3D/scene.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/3D/star_sky.svelte", () => ({ default: () => {} }));
vi.mock("@threlte/core", () => ({ Canvas: () => {} }));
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
const B = "bbbbbbbbbbbbbbb";
const C = "ccccccccccccccc";
const D = "ddddddddddddddd";
const names: Record<string, string> = { [B]: "bob", [C]: "cat", [D]: "dan" };

function row(id: string, author: string, type: "trail" | "list" = "trail"): FeedItem {
    return {
        id,
        actor: author,
        item: `item-${id}`,
        type,
        created: "2026-12-01 10:00:00.000Z",
        expand: {
            item: {
                id: `item-${id}`,
                name: `${type} ${id}`,
                author,
                iri: `https://wanderer.test/api/v1/${type}/item-${id}`,
                public: true,
                description: "",
                photos: [],
                distance: 1000,
                duration: 600,
                elevation_gain: 10,
                elevation_loss: 10,
                ...(type === "list" ? { trails: [] } : {}),
                expand: { author: { id: author, preferred_username: names[author], domain: "wanderer.test" } },
            },
        },
    } as unknown as FeedItem;
}

// What the server holds, who the viewer blocked, and the requests the page made.
const server = {
    rows: [] as FeedItem[],
    blocked: new Set<string>(),
    requests: [] as { page: number; perPage: number }[],
    gate: null as null | { matches: (page: number, perPage: number) => boolean; waiting: (() => void)[] },
    failing: false,
    inflight: 0,
};

function visibleRows() {
    return server.rows.filter((r) => !server.blocked.has(r.expand.item.author));
}

async function fakeFetch(input: RequestInfo | URL): Promise<Response> {
    const url = new URL(String(input), "http://localhost");
    if (url.pathname !== "/api/v1/feed") return Response.json({}, { status: 404 });
    const page = Number(url.searchParams.get("page"));
    const perPage = Number(url.searchParams.get("perPage"));
    server.requests.push({ page, perPage });
    server.inflight++;
    try {
        // The server answers with what it holds when the request arrives, however late the answer is delivered.
        const all = visibleRows();
        const gate = server.gate;
        if (gate?.matches(page, perPage)) await new Promise<void>((resolve) => gate.waiting.push(resolve));
        if (server.failing && page === 1) return Response.json({ message: "down" }, { status: 500 });
        return Response.json({
            items: all.slice((page - 1) * perPage, page * perPage),
            page,
            perPage,
            totalItems: all.length,
            totalPages: Math.ceil(all.length / perPage),
        });
    } finally {
        server.inflight--;
    }
}

/** Holds every matching request until it is released, one at a time or all at once. */
function holdRequests(matches: (page: number, perPage: number) => boolean) {
    const gate = { matches, waiting: [] as (() => void)[] };
    server.gate = gate;
    return {
        held: () => gate.waiting.length,
        releaseNext: () => gate.waiting.shift()?.(),
        release: () => {
            gate.matches = () => false;
            gate.waiting.splice(0).forEach((resolve) => resolve());
        },
    };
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
    server.rows = [];
    server.blocked = new Set();
    server.requests = [];
    server.gate = null;
    server.failing = false;
    server.inflight = 0;
    vi.stubGlobal("fetch", vi.fn(fakeFetch));
    currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: VIEWER } as never);
    vi.mocked(blocks_create).mockImplementation((async (actor: string) => {
        server.blocked.add(actor);
        return { id: `k${actor}`, blocker: VIEWER, blocked: actor } as Block;
    }) as never);
    vi.mocked(blocks_for).mockResolvedValue(null);
    vi.mocked(blocks_delete).mockResolvedValue(undefined as never);
});

afterEach(async () => {
    expect(document.activeElement).not.toBe(document.body);
    closeReport();
    closeBlockDialog();
    blockDialog.pendingActorId = null;
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.unstubAllGlobals();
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

/** Waits until no feed request is running and the page has rendered its answer. */
async function idle() {
    await vi.waitFor(() => expect(server.inflight).toBe(0));
    await settle();
}

/** Mounts the home page with the feed the server holds. */
async function mountPage(rows: FeedItem[]) {
    server.rows = rows;
    const feed = await feed_index(1, 10, fakeFetch);
    server.requests = [];
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(Page, { target, props: { data: { trails: [], feed } } as never }), mount(ReportHost, { target }));
    flushSync();
    await settle();
    return target;
}

const cardIds = (target: HTMLElement) =>
    [...target.querySelectorAll<HTMLElement>("[data-feed-item]")].map((card) => card.dataset.feedItem);
const card = (target: HTMLElement, id: string) => target.querySelector<HTMLElement>(`[data-feed-item="${id}"]`)!;
const column = (target: HTMLElement) => target.querySelector<HTMLElement>('[tabindex="-1"]')!;
const toasts = () => vi.mocked(show_toast).mock.calls.length;

async function startBlock(target: HTMLElement, id: string) {
    card(target, id).querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]')!.click();
    await settle();
    [...card(target, id).querySelectorAll<HTMLElement>('[role="menuitem"]')]
        .find((item) => item.textContent?.trim() === "Block user")!
        .click();
    await settle();
    [...document.querySelectorAll<HTMLButtonElement>("dialog[open] button")]
        .find((b) => b.textContent?.trim() === "Block user")!
        .click();
    await settleBlock();
}

async function blockFrom(target: HTMLElement, id: string) {
    await startBlock(target, id);
    if (!server.gate) await idle();
}

const sample = () => [row("r0", B), row("r1", C), row("r2", B), row("r3", B, "list"), row("r4", D)];

describe("blocking from the home feed", () => {
    it("removes every card of the person, keeps the order and moves focus to the next card", async () => {
        const target = await mountPage(sample());

        await blockFrom(target, "r0");

        expect(cardIds(target)).toEqual(["r1", "r4"]);
        expect(toasts()).toBe(1);
        expect(vi.mocked(show_toast).mock.calls[0][0].text).toBe("Blocked @bob@wanderer.test. You no longer see their content.");
        expect(document.activeElement).toBe(card(target, "r1").querySelector("[data-feed-link]"));
    });

    it("moves focus to the nearest remaining card before the last one", async () => {
        const target = await mountPage([row("r0", C), row("r1", B), row("r2", D), row("r3", B)]);

        await blockFrom(target, "r3");

        expect(cardIds(target)).toEqual(["r0", "r2"]);
        expect(document.activeElement).toBe(card(target, "r2").querySelector("[data-feed-link]"));
    });

    it("shows the empty state and focuses the feed when every card was the person's", async () => {
        const target = await mountPage([row("r0", B), row("r1", B, "list"), row("r2", B)]);

        await blockFrom(target, "r2");

        expect(cardIds(target)).toEqual([]);
        expect(target.textContent).toContain("Your feed is empty");
        expect(document.activeElement).toBe(column(target));
        expect(toasts()).toBe(1);
    });

    it("keeps focus on the same card when the card that was blocked from is not the first one", async () => {
        const target = await mountPage([row("r0", C), row("r1", B), row("r2", D)]);

        await blockFrom(target, "r1");

        expect(cardIds(target)).toEqual(["r0", "r2"]);
        expect(document.activeElement).toBe(card(target, "r2").querySelector("[data-feed-link]"));
    });

    it("removes the cards before the reload has answered and keeps the other cards while it runs", async () => {
        const target = await mountPage(sample());
        const reload = holdRequests((page) => page === 1);

        await blockFrom(target, "r0");

        expect(server.requests).toEqual([{ page: 1, perPage: 10 }]);
        expect(reload.held()).toBe(1);
        expect(cardIds(target)).toEqual(["r1", "r4"]);
        expect(toasts()).toBe(1);
        expect(document.activeElement).toBe(card(target, "r1").querySelector("[data-feed-link]"));

        reload.release();
        await idle();
        expect(cardIds(target)).toEqual(["r1", "r4"]);
    });

    it("holds back scrolling while the feed reloads", async () => {
        const target = await mountPage(sample());
        const reload = holdRequests((page) => page === 1);

        await blockFrom(target, "r0");
        server.requests = [];
        window.dispatchEvent(new Event("scroll"));
        await settle();
        expect(server.requests).toEqual([]);

        reload.release();
        await idle();
        window.dispatchEvent(new Event("scroll"));
        await idle();
        expect(server.requests).toEqual([{ page: 2, perPage: 10 }]);
    });

    it("loads the pages shown so far again in one request", async () => {
        const rows = Array.from({ length: 25 }, (_, i) => row(`r${i}`, i % 2 ? C : D));
        rows.splice(3, 0, row("rb", B));
        const target = await mountPage(rows);
        window.dispatchEvent(new Event("scroll"));
        await settle();
        expect(cardIds(target)).toHaveLength(20);
        server.requests = [];

        await blockFrom(target, "rb");

        expect(server.requests).toEqual([{ page: 1, perPage: 20 }]);
        expect(cardIds(target)).toHaveLength(20);
        expect(cardIds(target)).not.toContain("rb");
    });

    it("waits for a page that is already on its way and removes the person's cards from it too", async () => {
        const rows = [row("r0", B), ...Array.from({ length: 9 }, (_, i) => row(`s${i}`, C)), row("p0", B), row("p1", D), row("p2", B)];
        const target = await mountPage(rows);
        const held = holdRequests((page, perPage) => (page === 2 && perPage === 10) || (page === 1 && perPage === 20));

        window.dispatchEvent(new Event("scroll"));
        await settle();
        expect(held.held()).toBe(1);
        await startBlock(target, "r0");
        expect(cardIds(target)).toContain("r0");
        expect(toasts()).toBe(0);

        // Once the page has arrived the reload is on its way, and scrolling stays held back.
        held.releaseNext();
        await vi.waitFor(() => expect(held.held()).toBe(1));
        await settle();
        expect(server.requests.map((r) => `${r.page}:${r.perPage}`)).toEqual(["2:10", "1:20"]);
        server.requests = [];
        window.dispatchEvent(new Event("scroll"));
        await settle();
        expect(server.requests).toEqual([]);

        held.release();
        await idle();

        expect(cardIds(target).filter((id) => ["r0", "p0", "p2"].includes(id!))).toEqual([]);
        expect(cardIds(target)).toContain("p1");
        expect(toasts()).toBe(1);
    });

    it("continues with the next page after the reload and shows no card twice", async () => {
        const rows = Array.from({ length: 35 }, (_, i) => row(`r${i}`, i === 4 || i === 12 ? B : i % 2 ? C : D));
        const target = await mountPage(rows);
        window.dispatchEvent(new Event("scroll"));
        await settle();
        server.requests = [];

        await blockFrom(target, "r4");
        expect(server.requests).toEqual([{ page: 1, perPage: 20 }]);
        expect(cardIds(target)).toEqual(rows.map((r) => r.id).filter((id) => id !== "r4" && id !== "r12").slice(0, 20));
        server.requests = [];

        window.dispatchEvent(new Event("scroll"));
        await settle();

        expect(server.requests).toEqual([{ page: 3, perPage: 10 }]);
        const ids = cardIds(target);
        expect(new Set(ids).size).toBe(ids.length);
        expect(ids).toEqual(rows.map((r) => r.id).filter((id) => id !== "r4" && id !== "r12").slice(0, 30));
    });

    it("removes the cards and shows the toast when the reload fails", async () => {
        const target = await mountPage(sample());
        server.failing = true;

        await blockFrom(target, "r2");

        expect(cardIds(target)).toEqual(["r1", "r4"]);
        expect(toasts()).toBe(1);
        expect(document.activeElement).toBe(card(target, "r4").querySelector("[data-feed-link]"));
    });

    it("does not bring the person's cards back when an older reload answers late", async () => {
        const target = await mountPage([row("r0", B), row("r1", C), row("r2", D), row("r3", C)]);
        const reloads = holdRequests((page) => page === 1);

        await blockFrom(target, "r0");
        await blockFrom(target, "r1");
        expect(cardIds(target)).toEqual(["r2"]);
        expect(reloads.held()).toBe(1);

        // The first answer was made before the second block and still lists the second person.
        reloads.releaseNext();
        await vi.waitFor(() => expect(reloads.held()).toBe(1));
        await settle();
        expect(cardIds(target)).toEqual(["r2"]);
        server.requests = [];
        window.dispatchEvent(new Event("scroll"));
        await settle();
        expect(server.requests).toEqual([]);

        reloads.release();
        await idle();
        expect(cardIds(target)).toEqual(["r2"]);
    });
});
