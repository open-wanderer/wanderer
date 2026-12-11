import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import type { List } from "#lib/models/list.ts";
import type { Trail } from "#lib/models/trail.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { lists_search_filter, lists_show } from "#lib/stores/list_store.ts";
import { closeReport } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { trails_show } from "#lib/stores/trail_store.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import { goto, refreshAll } from "$app/navigation";
import ReportHost from "#lib/components/report/report_host.svelte";
import Page from "./+page.svelte";
import { page, route } from "./page_state_mock.svelte.ts";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => import("./page_state_mock.svelte.ts"));
vi.mock("$app/env", () => ({ browser: true }));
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
vi.mock("#lib/stores/list_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/list_store.ts")>()),
    lists_show: vi.fn(),
    lists_search_filter: vi.fn(),
    lists_delete: vi.fn(),
}));
vi.mock("#lib/stores/trail_store.ts", () => ({ trails_show: vi.fn(), fetchGPX: vi.fn() }));
vi.mock("#lib/components/trail/trail_info_panel.svelte", async () => ({
    default: (await import("./trail_info_panel_harness.svelte")).default,
}));
vi.mock("#lib/components/trail/map_with_elevation_maplibre.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/list/list_search_bar.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/list/list_share_modal.svelte", () => ({ default: () => {} }));
vi.mock("maplibre-gl", () => ({}));

const VIEWER = "vvvvvvvvvvvvvvv";
const BOB = "bbbbbbbbbbbbbbb";
const CAT = "ccccccccccccccc";
const names: Record<string, string> = { [VIEWER]: "me", [BOB]: "bob", [CAT]: "cat" };
const BOB_HANDLE = "@bob@wanderer.test";
const CAT_HANDLE = "@cat@wanderer.test";

function makeTrail(id: string, author: string): Trail {
    return {
        id,
        name: `Trail ${id}`,
        author,
        public: true,
        photos: [],
        tags: [],
        iri: `https://wanderer.test/api/v1/trail/${id}`,
        expand: { author: { id: author, preferred_username: names[author] } },
    } as unknown as Trail;
}

function makeList(id: string, author: string, trails: Trail[] = [], isPublic = true): List {
    return {
        id,
        name: `List ${id} of ${names[author]}`,
        author,
        public: isPublic,
        description: "",
        iri: `https://wanderer.test/api/v1/list/${id}`,
        trails: trails.map((t) => t.id),
        expand: { author: { id: author, preferred_username: names[author] }, trails },
    } as unknown as List;
}

const row = (actor: string) => ({ id: `k${actor}`, blocker: VIEWER, blocked: actor }) as Block;

// A stand-in for the server and the router: what exists, who is blocked, and what each address loads.
const server = {
    lists: new Map<string, List>(),
    sharedOnly: new Set<string>(),
    blocked: new Set<string>(),
};
let currentPath = "/lists";

function visibleLists() {
    return [...server.lists.values()].filter((l) => !server.blocked.has(l.author));
}

function loadRoute(path: string) {
    currentPath = path;
    const match = path.match(/^\/lists\/([^/]+)\/([^/]+)$/);
    if (!match) {
        page.params = {};
        route.data = {
            lists: { items: visibleLists(), page: 1, totalPages: 1, totalHits: 0, hits: [] },
            filter: page.data.filter,
            block: null,
        };
        return;
    }
    const list = server.lists.get(match[2])!;
    page.params = { handle: match[1], id: match[2] };
    route.data = {
        lists: { items: [list], page: 1, totalPages: 1, totalHits: 1, hits: [] },
        filter: page.data.filter,
        block: server.blocked.has(list.author) ? row(list.author) : null,
    };
}

function installServer() {
    vi.mocked(goto).mockImplementation(async (url) => {
        await Promise.resolve();
        loadRoute(String(url));
    });
    vi.mocked(refreshAll).mockImplementation(async () => {
        await Promise.resolve();
        loadRoute(currentPath);
    });
    vi.mocked(blocks_create).mockImplementation(async (actor: string) => {
        server.blocked.add(actor);
        return row(actor);
    });
    vi.mocked(blocks_delete).mockImplementation((async (block: Block) => {
        server.blocked.delete(block.blocked);
    }) as never);
    vi.mocked(blocks_for).mockImplementation(async (actor: string) => (server.blocked.has(actor) ? row(actor) : null));
    vi.mocked(lists_show).mockImplementation((async (id: string, _handle: string, _f: unknown, opts?: { showBlocked?: string }) => {
        const list = server.lists.get(id)!;
        if (server.sharedOnly.has(id) && server.blocked.has(list.author)) throw new APIError(404, "not found", []);
        const trails = (list.expand?.trails ?? []).filter(
            (t) => !server.blocked.has(t.author) || opts?.showBlocked === t.author,
        );
        return { ...list, trails: trails.map((t) => t.id), expand: { ...list.expand, trails } };
    }) as never);
    vi.mocked(lists_search_filter).mockImplementation((async () => ({
        items: visibleLists(),
        page: 1,
        totalPages: 1,
        totalHits: 0,
        hits: [],
    })) as never);
    vi.mocked(trails_show).mockImplementation((async (id: string) => {
        for (const list of server.lists.values()) {
            const found = list.expand?.trails?.find((t) => t.id === id);
            if (found) return found;
        }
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
    Element.prototype.scrollTo = vi.fn() as unknown as typeof Element.prototype.scrollTo;
    window.scrollTo = vi.fn() as unknown as typeof window.scrollTo;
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
    vi.stubGlobal(
        "ResizeObserver",
        class {
            observe() {}
            unobserve() {}
            disconnect() {}
        },
    );
});

beforeEach(() => {
    currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: VIEWER, username: "me" } as never);
    server.lists = new Map();
    server.sharedOnly = new Set();
    server.blocked = new Set();
    installServer();
});

afterEach(async () => {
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

async function mountPage(path: string) {
    loadRoute(path);
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(
        mount(Page, {
            target,
            props: {
                get data() {
                    return route.data;
                },
            },
        }),
        mount(ReportHost, { target }),
    );
    flushSync();
    await settle();
    return target;
}

const trigger = (target: HTMLElement) =>
    target.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]')!;
const menuTexts = (target: HTMLElement) =>
    [...target.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());
const noticeTitle = (target: HTMLElement) => target.querySelector<HTMLElement>("[data-blocked-notice] h2");
const cards = (target: HTMLElement) => [...target.querySelectorAll<HTMLElement>(".list-list-item")];
const buttonNamed = (root: ParentNode, name: string) =>
    [...root.querySelectorAll<HTMLButtonElement>("button")].find((b) => b.textContent?.trim() === name);
const blockedToasts = () =>
    vi.mocked(show_toast).mock.calls.filter(([toast]) => String((toast as { text?: string }).text).startsWith("Blocked "));

async function choose(target: HTMLElement, name: string) {
    trigger(target).click();
    await settle();
    [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((i) => i.textContent?.trim() === name)!.click();
    await settle();
}

async function blockFromMenu(target: HTMLElement) {
    await choose(target, "Block user");
    buttonNamed(document.querySelector("dialog[open]")!, "Block user")!.click();
    await settleBlock();
}

async function openCard(target: HTMLElement, index: number) {
    cards(target)[index].click();
    await settle();
}

const bobTrail = makeTrail("t0000000000001b", BOB);
const catTrail = makeTrail("t0000000000002c", CAT);

function seed() {
    server.lists.set("l0000000000001b", makeList("l0000000000001b", BOB, [bobTrail]));
    server.lists.set("l0000000000002c", makeList("l0000000000002c", CAT, [catTrail]));
    server.lists.set("l0000000000003b", makeList("l0000000000003b", BOB, [bobTrail], false));
    server.sharedOnly.add("l0000000000003b");
}

describe("a list opened at its own address", () => {
    for (const [name, id] of [
        ["public", "l0000000000001b"],
        ["private and shared with the viewer", "l0000000000003b"],
    ]) {
        it(`shows the notice in place after a block, ${name}`, async () => {
            seed();
            const target = await mountPage(`/lists/${BOB_HANDLE}/${id}`);
            expect(target.textContent).toContain("List " + id);
            vi.mocked(lists_show).mockClear();

            await blockFromMenu(target);

            expect(blocks_create).toHaveBeenCalledExactlyOnceWith(BOB);
            expect(noticeTitle(target)).not.toBeNull();
            expect(document.activeElement).toBe(noticeTitle(target));
            expect(target.textContent).not.toContain("List " + id);
            expect(lists_show).not.toHaveBeenCalled();
            expect(refreshAll).not.toHaveBeenCalled();
            expect(goto).not.toHaveBeenCalled();
            expect(blockedToasts()).toHaveLength(0);
            expect(page.params).toEqual({ handle: BOB_HANDLE, id });
        });
    }

    it("reveals the list with Show anyway and unblocks from its menu with the block that was made", async () => {
        seed();
        const target = await mountPage(`/lists/${BOB_HANDLE}/l0000000000001b`);
        await blockFromMenu(target);
        vi.mocked(lists_show).mockClear();

        buttonNamed(target, "Show anyway")!.click();
        await settle();

        expect(lists_show).toHaveBeenCalledExactlyOnceWith("l0000000000001b", BOB_HANDLE, expect.anything(), {
            showBlocked: BOB,
        });
        expect(target.textContent).toContain("List l0000000000001b");
        trigger(target).click();
        await settle();
        expect(menuTexts(target)).toEqual(["Report list", "Unblock user"]);
        trigger(target).click();
        await settle();

        await choose(target, "Unblock user");
        await settle();

        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(row(BOB));
        expect(blocks_for).not.toHaveBeenCalled();
        expect(noticeTitle(target)).toBeNull();
        expect(target.textContent).toContain("List l0000000000001b");
        expect(document.activeElement).not.toBe(document.body);
    });

    it("unblocks from the notice with the block that was made", async () => {
        seed();
        const target = await mountPage(`/lists/${BOB_HANDLE}/l0000000000001b`);
        await blockFromMenu(target);

        buttonNamed(target, "Unblock user")!.click();
        await settle();

        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(row(BOB));
        expect(noticeTitle(target)).toBeNull();
        expect(target.textContent).toContain("List l0000000000001b");
    });
});

describe("a list opened from the overview", () => {
    it("moves a public list to its own address and shows the notice there", async () => {
        seed();
        const target = await mountPage("/lists");
        await openCard(target, 0);
        expect(target.textContent).toContain("List l0000000000001b");

        await blockFromMenu(target);

        expect(goto).toHaveBeenCalledExactlyOnceWith(`/lists/${BOB_HANDLE}/l0000000000001b`, {
            reset: false,
        });
        expect(noticeTitle(target)).not.toBeNull();
        expect(document.activeElement).toBe(noticeTitle(target));
        expect(target.textContent).not.toContain("List l0000000000001b");
        expect(blockedToasts()).toHaveLength(0);
        expect(refreshAll).not.toHaveBeenCalled();
    });

    it("offers Show anyway and Unblock at the new address, and Back leads to an overview without the person's lists", async () => {
        seed();
        const target = await mountPage("/lists");
        await openCard(target, 0);
        await blockFromMenu(target);

        buttonNamed(target, "Show anyway")!.click();
        await settle();
        expect(target.textContent).toContain("List l0000000000001b");
        buttonNamed(target, "Hide content again")!.click();
        await settle();

        // The browser's Back button leads to the overview address again.
        loadRoute("/lists");
        await settle();

        expect(noticeTitle(target)).toBeNull();
        expect(cards(target).map((c) => c.textContent)).toEqual([expect.stringContaining("List l0000000000002c")]);
        expect(target.textContent).not.toContain("l0000000000001b");
        expect(target.textContent).not.toContain("l0000000000003b");
    });

    it("also moves to the address of a list opened after Back from another direct link", async () => {
        seed();
        const target = await mountPage(`/lists/${CAT_HANDLE}/l0000000000002c`);
        target.querySelector<HTMLButtonElement>('button[aria-label="Back"]')!.click();
        await settle();
        await vi.waitFor(() => expect(cards(target).length).toBe(3));
        const bobCard = cards(target).findIndex((c) => c.textContent?.includes("l0000000000001b"));

        await openCard(target, bobCard);
        await blockFromMenu(target);

        expect(goto).toHaveBeenCalledExactlyOnceWith(`/lists/${BOB_HANDLE}/l0000000000001b`, {
            reset: false,
        });
        expect(document.activeElement).toBe(noticeTitle(target));
    });

    it("returns a private shared list to the overview without it, with one toast and focus on the first list", async () => {
        seed();
        const target = await mountPage("/lists");
        const index = cards(target).findIndex((c) => c.textContent?.includes("l0000000000003b"));
        await openCard(target, index);
        expect(target.textContent).toContain("List l0000000000003b");
        vi.mocked(lists_search_filter).mockClear();

        await blockFromMenu(target);
        await vi.waitFor(() => expect(lists_search_filter).toHaveBeenCalledTimes(1));
        await settle();

        expect(goto).not.toHaveBeenCalled();
        expect(noticeTitle(target)).toBeNull();
        expect(target.textContent).not.toContain("l0000000000003b");
        expect(target.textContent).not.toContain("l0000000000001b");
        expect(cards(target)).toHaveLength(1);
        expect(blockedToasts()).toHaveLength(1);
        expect(blockedToasts()[0][0]).toMatchObject({ text: expect.stringContaining(BOB_HANDLE) });
        expect(document.activeElement).toBe(cards(target)[0]);
    });

    it("puts focus on the main region when no list is left", async () => {
        server.lists.set("l0000000000003b", makeList("l0000000000003b", BOB, [bobTrail], false));
        server.sharedOnly.add("l0000000000003b");
        const target = await mountPage("/lists");
        await openCard(target, 0);

        await blockFromMenu(target);
        await vi.waitFor(() => expect(lists_search_filter).toHaveBeenCalledTimes(1));
        await settle();

        expect(cards(target)).toHaveLength(0);
        expect(target.querySelector('img[alt^="Empty State"]')).not.toBeNull();
        expect(document.activeElement).toBe(target.querySelector("main"));
        expect(blockedToasts()).toHaveLength(1);
    });
});

describe("a blocked list", () => {
    it("is replaced by the overview when the route leaves it", async () => {
        seed();
        server.blocked.add(BOB);
        const target = await mountPage(`/lists/${BOB_HANDLE}/l0000000000001b`);
        expect(noticeTitle(target)).not.toBeNull();
        buttonNamed(target, "Show anyway")!.click();
        await settle();
        expect(target.textContent).toContain("List l0000000000001b");

        loadRoute("/lists");
        await settle();

        expect(noticeTitle(target)).toBeNull();
        expect(cards(target)).toHaveLength(1);
        expect(target.textContent).toContain("List l0000000000002c");
        expect(target.textContent).not.toContain("l0000000000001b");
        expect(target.textContent).not.toContain("l0000000000003b");
        expect(target.textContent).not.toContain("Trail t0000000000001b");
    });

    it("is replaced by the overview when the route leaves the notice", async () => {
        seed();
        server.blocked.add(BOB);
        const target = await mountPage(`/lists/${BOB_HANDLE}/l0000000000001b`);

        loadRoute("/lists");
        await settle();

        expect(target.textContent).not.toContain("l0000000000001b");
        expect(cards(target)).toHaveLength(1);
    });

    it("is replaced by the overview when the route leaves a notice that was made on the page", async () => {
        seed();
        const target = await mountPage(`/lists/${BOB_HANDLE}/l0000000000001b`);
        await blockFromMenu(target);

        loadRoute("/lists");
        await settle();

        expect(noticeTitle(target)).toBeNull();
        expect(target.textContent).not.toContain("l0000000000001b");
        expect(cards(target)).toHaveLength(1);
    });
});

describe("the menu of a list", () => {
    it("is left out for a signed-out visitor", async () => {
        seed();
        currentUser.set(null as never);
        const target = await mountPage(`/lists/${BOB_HANDLE}/l0000000000001b`);

        expect(target.textContent).toContain("List l0000000000001b");
        expect(trigger(target)).toBeNull();
    });

    it("is not offered to the owner as a place to report or block", async () => {
        seed();
        currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: BOB, username: "bob" } as never);
        const target = await mountPage(`/lists/${BOB_HANDLE}/l0000000000001b`);
        trigger(target).click();
        await settle();

        expect(menuTexts(target)).not.toContain("Report list");
        expect(menuTexts(target)).not.toContain("Block user");
    });
});
