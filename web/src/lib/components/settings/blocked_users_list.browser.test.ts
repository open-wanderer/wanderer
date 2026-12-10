import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Actor } from "#lib/models/activitypub/actor.ts";
import { Block } from "#lib/models/block.ts";
import { blocks_index } from "#lib/stores/block_store.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { unblockUser } from "#lib/util/block_util.ts";
import type { ListResult } from "pocketbase";
import BlockedUsersList from "./blocked_users_list.svelte";

vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/util/block_util.ts", () => ({ unblockUser: vi.fn(() => Promise.resolve()) }));
vi.mock("#lib/stores/block_store.ts", () => ({ blocks_index: vi.fn() }));

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.clearAllMocks();
});

function actor(n: number, overrides: Partial<Actor> = {}): Actor {
    return {
        id: `actor${String(n).padStart(10, "0")}`,
        username: `Hiker ${n}`,
        preferred_username: `hiker${n}`,
        domain: "remote.example",
        iri: `https://remote.example/users/hiker${n}`,
        inbox: `https://remote.example/users/hiker${n}/inbox`,
        icon: `https://remote.example/avatars/${n}.png`,
        is_local: false,
        public_key: "",
        last_fetched: "",
        ...overrides,
    };
}

function block(n: number, overrides: { actor?: Partial<Actor> | null; created?: string } = {}): Block {
    const row = new Block("blockerblockerr1", `actor${String(n).padStart(10, "0")}`);
    row.id = `block${String(n).padStart(10, "0")}`;
    row.created = overrides.created ?? `2026-12-${String(30 - n).padStart(2, "0")} 10:00:00.000Z`;
    row.expand = overrides.actor === null ? {} : { blocked: actor(n, overrides.actor) };
    return row;
}

function page(items: Block[], totalPages = 1): ListResult<Block> {
    return { items, page: 1, perPage: 20, totalItems: items.length, totalPages };
}

function mountList(props: { initial: ListResult<Block> | null; error?: boolean }) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(BlockedUsersList, { target, props }));
    flushSync();
    return target;
}

function deferred<T>() {
    let resolve!: (value: T) => void;
    const promise = new Promise<T>((res) => {
        resolve = res;
    });
    return { promise, resolve };
}

async function settle() {
    for (let i = 0; i < 5; i++) await tick();
}

const rows = (target: HTMLElement) => [...target.querySelectorAll("li")];
const unblockButtons = (target: HTMLElement) =>
    [...target.querySelectorAll<HTMLButtonElement>("li button")];
const loadMore = (target: HTMLElement) =>
    [...target.querySelectorAll<HTMLButtonElement>("button")].find(
        (b) => b.textContent?.trim() === "Load more users",
    );
const heading = (target: HTMLElement) => target.querySelector<HTMLElement>("h4")!;

describe("empty state", () => {
    it("shows the heading, description and hint without a list container", () => {
        const target = mountList({ initial: page([]) });
        expect(heading(target).textContent?.trim()).toBe("Blocked users");
        expect(target.textContent).toContain(messages["blocked-users-description"]);
        expect(target.textContent).toContain("You have not blocked anyone");
        expect(target.textContent).toContain(messages["blocked-users-empty-hint"]);
        expect(target.querySelector("ul")).toBeNull();
        expect(loadMore(target)).toBeUndefined();
    });
});

describe("load error", () => {
    it("shows the inline error and no rows or empty state", () => {
        const target = mountList({ initial: null, error: true });
        expect(target.textContent).toContain(messages["error-loading-blocked-users"]);
        expect(target.querySelector("ul")).toBeNull();
        expect(target.textContent).not.toContain("You have not blocked anyone");
    });
});

describe("rows", () => {
    it("renders avatar, name link, handle, local date and the unblock button", () => {
        const row = block(1);
        const target = mountList({ initial: page([row]) });

        expect(rows(target)).toHaveLength(1);
        const img = target.querySelector("li img")!;
        expect(img.getAttribute("alt")).toBe("");
        expect(img.getAttribute("src")).toBe("https://remote.example/avatars/1.png");

        const link = target.querySelector<HTMLAnchorElement>("li a")!;
        expect(link.textContent?.trim()).toBe("Hiker 1");
        expect(link.getAttribute("href")).toBe("/profile/@hiker1@remote.example");

        const text = rows(target)[0].textContent!;
        expect(text).toContain("@hiker1@remote.example");
        const date = new Date("2026-12-29T10:00:00.000Z").toLocaleDateString(undefined, {
            month: "2-digit",
            day: "2-digit",
            year: "numeric",
        });
        expect(text).toContain(`Blocked on ${date}`);

        const button = unblockButtons(target)[0];
        expect(button.textContent?.trim()).toBe("Unblock user");
        expect(button.getAttribute("aria-label")).toBe("Unblock user @hiker1@remote.example");
    });

    it("links a local actor without a domain and falls back to the handle and initials", () => {
        const row = block(2, {
            actor: { is_local: true, domain: "wanderer.example", username: "", icon: "" },
        });
        const target = mountList({ initial: page([row]) });

        const link = target.querySelector<HTMLAnchorElement>("li a")!;
        expect(link.getAttribute("href")).toBe("/profile/@hiker2");
        expect(link.textContent?.trim()).toBe("@hiker2");
        expect(target.querySelector("li img")!.getAttribute("src")).toContain("initials");
    });

    it("does not render a row without an expanded actor", () => {
        const target = mountList({ initial: page([block(1, { actor: null }), block(2)]) });
        expect(rows(target)).toHaveLength(1);
        expect(rows(target)[0].textContent).toContain("hiker2");
    });

    it("renders text only for a handle that looks like markup", () => {
        const row = block(3, { actor: { username: "<b id='x'>bold</b>" } });
        const target = mountList({ initial: page([row]) });
        expect(target.querySelector("#x")).toBeNull();
        expect(rows(target)[0].textContent).toContain("<b id='x'>bold</b>");
    });

    it("never uses scroll-triggered loading", async () => {
        const source = await import("./blocked_users_list.svelte?raw");
        expect(source.default).not.toMatch(/IntersectionObserver|onscroll/);
    });
});

describe("paging", () => {
    it("shows Load more users only when more pages exist", () => {
        expect(loadMore(mountList({ initial: page([block(1)], 2) }))).toBeDefined();
        expect(loadMore(mountList({ initial: page([block(2)], 1) }))).toBeUndefined();
    });

    it("continues after the last row, disables the button while fetching and appends", async () => {
        const first = [block(1), block(2)];
        const pending = deferred<ListResult<Block>>();
        vi.mocked(blocks_index).mockReturnValueOnce(pending.promise);

        const target = mountList({ initial: page(first, 2) });
        const button = loadMore(target)!;
        button.click();
        await settle();

        expect(blocks_index).toHaveBeenCalledTimes(1);
        expect(blocks_index).toHaveBeenCalledWith(20, expect.any(Function), first[1]);
        expect(loadMore(target)!.disabled).toBe(true);

        loadMore(target)!.click();
        await settle();
        expect(blocks_index).toHaveBeenCalledTimes(1);

        pending.resolve(page([block(3)], 2));
        await settle();

        expect(rows(target)).toHaveLength(3);
        expect(loadMore(target)!.disabled).toBe(false);
    });

    it("keeps focus on the button while more pages remain", async () => {
        vi.mocked(blocks_index).mockResolvedValueOnce(page([block(3)], 2));
        const target = mountList({ initial: page([block(1), block(2)], 2) });

        loadMore(target)!.focus();
        loadMore(target)!.click();
        await settle();

        expect(document.activeElement).toBe(loadMore(target));
    });

    it("moves focus to the first new row when the button disappears", async () => {
        vi.mocked(blocks_index).mockResolvedValueOnce(page([block(3), block(4)], 1));
        const target = mountList({ initial: page([block(1), block(2)], 2) });

        loadMore(target)!.focus();
        loadMore(target)!.click();
        await settle();

        expect(loadMore(target)).toBeUndefined();
        expect(rows(target)).toHaveLength(4);
        expect(document.activeElement).toBe(rows(target)[2].querySelector("a"));
    });

    it("continues from the last loaded row even after a row was unblocked", async () => {
        const first = [block(1), block(2)];
        vi.mocked(blocks_index).mockResolvedValueOnce(page([block(3)], 1));
        const target = mountList({ initial: page(first, 2) });

        unblockButtons(target)[1].click();
        await settle();
        expect(rows(target)).toHaveLength(1);

        loadMore(target)!.click();
        await settle();

        expect(blocks_index).toHaveBeenCalledWith(20, expect.any(Function), first[1]);
        expect(rows(target)).toHaveLength(2);
    });

    it("keeps the rows and reports a failed fetch", async () => {
        vi.mocked(blocks_index).mockRejectedValueOnce(new Error("offline"));
        const target = mountList({ initial: page([block(1)], 2) });

        loadMore(target)!.click();
        await settle();

        expect(rows(target)).toHaveLength(1);
        expect(loadMore(target)!.disabled).toBe(false);
        expect(show_toast).toHaveBeenCalledWith(
            expect.objectContaining({ type: "error", text: messages["error-loading-blocked-users"] }),
        );
    });
});

describe("unblock", () => {
    it("unblocks without reloading the page data and removes the row", async () => {
        const items = [block(1), block(2), block(3)];
        const target = mountList({ initial: page(items) });

        unblockButtons(target)[1].click();
        await settle();

        expect(unblockUser).toHaveBeenCalledWith(items[1], "@hiker2@remote.example", { refresh: false });
        expect(rows(target)).toHaveLength(2);
        expect(target.textContent).not.toContain("hiker2");
    });

    it("moves focus to the next row's button", async () => {
        const target = mountList({ initial: page([block(1), block(2), block(3)]) });

        unblockButtons(target)[1].click();
        await settle();

        expect(document.activeElement).toBe(unblockButtons(target)[1]);
        expect(document.activeElement?.getAttribute("aria-label")).toContain("hiker3");
    });

    it("moves focus to the previous row's button for the last row", async () => {
        const target = mountList({ initial: page([block(1), block(2)]) });

        unblockButtons(target)[1].click();
        await settle();

        expect(document.activeElement).toBe(unblockButtons(target)[0]);
    });

    it("moves focus to the section heading after the only row and shows the empty state", async () => {
        const target = mountList({ initial: page([block(1)]) });

        unblockButtons(target)[0].click();
        await settle();

        expect(heading(target).getAttribute("tabindex")).toBe("-1");
        expect(document.activeElement).toBe(heading(target));
        expect(target.textContent).toContain("You have not blocked anyone");
        expect(target.querySelector("ul")).toBeNull();
    });

    it("keeps the row, re-enables the button and shows the error toast on failure", async () => {
        vi.mocked(unblockUser).mockRejectedValueOnce(new Error("nope"));
        const target = mountList({ initial: page([block(1), block(2)]) });

        unblockButtons(target)[0].click();
        await settle();

        expect(rows(target)).toHaveLength(2);
        expect(unblockButtons(target)[0].disabled).toBe(false);
        expect(show_toast).toHaveBeenCalledWith(
            expect.objectContaining({ type: "error", text: messages["error-unblocking-user"] }),
        );
    });

    it("disables the row's button while the request runs", async () => {
        const pending = deferred<void>();
        vi.mocked(unblockUser).mockReturnValueOnce(pending.promise);
        const target = mountList({ initial: page([block(1), block(2)]) });

        unblockButtons(target)[0].click();
        await settle();
        expect(unblockButtons(target)[0].disabled).toBe(true);

        unblockButtons(target)[0].click();
        await settle();
        expect(unblockUser).toHaveBeenCalledTimes(1);

        pending.resolve();
        await settle();
        expect(rows(target)).toHaveLength(1);
    });
});
