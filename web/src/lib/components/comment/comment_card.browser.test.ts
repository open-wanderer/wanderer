import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block, ViewerBlock } from "#lib/models/block.ts";
import type { Comment } from "#lib/models/comment.ts";
import { blockDialog, closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_create, blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import ReportHost from "../report/report_host.svelte";
import CommentCard from "./comment_card.svelte";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({ page: { params: {}, url: new URL("https://wanderer.test/") } }));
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
vi.mock("../base/editor.svelte", () => ({ default: () => {} }));

const VIEWER = "vvvvvvvvvvvvvvv";
const BOB = "bbbbbbbbbbbbbbb";
const EVE = "eeeeeeeeeeeeeee";

function comment(
    id: string,
    author: string,
    name: string,
    viewerBlock?: ViewerBlock,
    text = `<p>Words by ${name}</p>`,
): Comment {
    return {
        ...(viewerBlock ? { viewer_block: viewerBlock } : {}),
        id,
        author,
        trail: "ttttttttttttttt",
        text,
        created: "2026-12-01T10:00:00Z",
        updated: "2026-12-01T10:00:00Z",
        iri: `https://wanderer.test/api/v1/comment/${id}`,
        expand: { author: { id: author, preferred_username: name, icon: "" } },
    } as unknown as Comment;
}

const bobsBlock: ViewerBlock = { id: "kkkkkkkkkkkkkkk", created: "2026-12-02T10:00:00Z" };
const bobsComment = comment("cccccccccccccc1", BOB, "bob");
const blockedBobsComment = comment("cccccccccccccc4", BOB, "bob", bobsBlock);
const evesComment = comment("cccccccccccccc2", EVE, "eve");
const ownComment = comment("cccccccccccccc3", VIEWER, "me");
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

function mountCards(cards: Array<{ comment: Comment } & Record<string, unknown>>) {
    const target = document.createElement("div");
    document.body.append(target);
    for (const props of cards) {
        const holder = document.createElement("div");
        target.append(holder);
        mounted.push(mount(CommentCard, { target: holder, props: { mode: "show", ...props } }));
    }
    mounted.push(mount(ReportHost, { target }));
    flushSync();
    return target;
}

const cardOf = (target: HTMLElement, id: string) => target.querySelector<HTMLElement>(`[data-comment-id="${id}"]`)!;
const trigger = (card: HTMLElement) => card.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"]');
const menuTexts = (card: HTMLElement) =>
    [...card.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());

async function openMenu(card: HTMLElement) {
    trigger(card)!.click();
    await settle();
}

function choose(card: HTMLElement, name: string) {
    [...card.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === name)!.click();
}

function confirmDialog() {
    [...document.querySelectorAll<HTMLButtonElement>("dialog[open] button")]
        .find((b) => b.textContent?.trim() === "Block user")!
        .click();
}

describe("the menu on a comment by somebody else", () => {
    it("has a labelled trigger and holds Report comment and Block user without a separator", async () => {
        const target = mountCards([{ comment: bobsComment }]);
        const card = cardOf(target, bobsComment.id!);
        const button = trigger(card)!;

        expect(button.getAttribute("aria-haspopup")).toBe("menu");
        expect(button.getAttribute("aria-expanded")).toBe("false");
        await openMenu(card);

        expect(button.getAttribute("aria-expanded")).toBe("true");
        expect(menuTexts(card)).toEqual(["Report comment", "Block user"]);
        expect(card.querySelector('[role="separator"]')).toBeNull();
        expect(card.querySelector('button[aria-label="Edit comment"]')).toBeNull();
        expect(card.querySelector('button[aria-label="Delete comment"]')).toBeNull();
    });

    it("sits at the right edge of the header in a column that may shrink", () => {
        const target = mountCards([{ comment: bobsComment }]);
        const card = cardOf(target, bobsComment.id!);

        expect(trigger(card)!.closest(".ml-auto")).not.toBeNull();
        expect(card.querySelector(".min-w-0.flex-1")).not.toBeNull();
    });

    it("offers Unblock user instead of Block user for a comment that carries the block", async () => {
        const target = mountCards([{ comment: blockedBobsComment }, { comment: evesComment }]);

        await openMenu(cardOf(target, blockedBobsComment.id!));
        expect(menuTexts(cardOf(target, blockedBobsComment.id!))).toEqual(["Report comment", "Unblock user"]);

        await openMenu(cardOf(target, evesComment.id!));
        expect(menuTexts(cardOf(target, evesComment.id!))).toEqual(["Report comment", "Block user"]);
    });
});

describe("own comments and visitors", () => {
    it("keeps the pencil and the trash can on an own comment and gives it no menu", () => {
        const target = mountCards([{ comment: ownComment, mode: "edit" }]);
        const card = cardOf(target, ownComment.id!);

        expect(trigger(card)).toBeNull();
        expect(card.querySelector('button[aria-label="Edit comment"]')).not.toBeNull();
        expect(card.querySelector('button[aria-label="Delete comment"]')).not.toBeNull();
    });

    it("gives no menu to a comment of the viewer's actor shown in show mode", () => {
        const target = mountCards([{ comment: ownComment }]);

        expect(trigger(cardOf(target, ownComment.id!))).toBeNull();
    });

    it("gives no menu to a signed-out visitor", () => {
        currentUser.set(null as never);
        const target = mountCards([{ comment: bobsComment }]);

        expect(trigger(cardOf(target, bobsComment.id!))).toBeNull();
    });
});

describe("choosing an entry", () => {
    it("opens the report dialog for this comment and hands the block row and the id to the parent", async () => {
        const onblocked = vi.fn();
        const target = mountCards([{ comment: bobsComment, onblocked }]);
        const card = cardOf(target, bobsComment.id!);
        await openMenu(card);
        choose(card, "Report comment");
        await settle();

        expect(reportDialog.target).toMatchObject({
            kind: "comment",
            id: bobsComment.id,
            title: "Words by bob",
            acct: "@bob@wanderer.test",
            authorId: BOB,
            authorBlocked: false,
        });
        await reportDialog.target!.onblocked!(blockOfBob);
        expect(onblocked).toHaveBeenCalledExactlyOnceWith(blockOfBob, bobsComment.id);
    });

    it("blocks the author of the row whose menu was used, not of another row", async () => {
        const onblocked = vi.fn();
        const target = mountCards([
            { comment: bobsComment, onblocked },
            { comment: evesComment, onblocked },
        ]);
        const card = cardOf(target, evesComment.id!);
        await openMenu(card);
        choose(card, "Block user");
        await settle();

        const dialog = document.querySelector<HTMLDialogElement>("dialog[open]")!;
        expect(dialog.querySelector("h3")?.textContent?.trim()).toBe("Block @eve@wanderer.test?");
        confirmDialog();
        await settleBlock();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(EVE);
        expect(onblocked).toHaveBeenCalledExactlyOnceWith(blockOfEve, evesComment.id);
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("confirms with the toast when the parent takes no step", async () => {
        const target = mountCards([{ comment: bobsComment }]);
        const card = cardOf(target, bobsComment.id!);
        await openMenu(card);
        choose(card, "Block user");
        await settle();
        confirmDialog();
        await settleBlock();

        expect(show_toast).toHaveBeenCalledOnce();
    });

    it("asks the parent to unblock when it gave a step", async () => {
        const onunblock = vi.fn();
        const target = mountCards([{ comment: blockedBobsComment, onunblock }]);
        const card = cardOf(target, blockedBobsComment.id!);
        await openMenu(card);
        choose(card, "Unblock user");
        await settle();

        expect(onunblock).toHaveBeenCalledOnce();
        expect(blocks_delete).not.toHaveBeenCalled();
    });

    it("removes the block the comment carries when the parent gave no step", async () => {
        const target = mountCards([{ comment: blockedBobsComment }]);
        const card = cardOf(target, blockedBobsComment.id!);
        await openMenu(card);
        choose(card, "Unblock user");
        await settle();

        expect(blocks_for).not.toHaveBeenCalled();
        expect(blocks_delete).toHaveBeenCalledExactlyOnceWith(bobsBlock);
    });

    it("hands the report dialog the blocked state of a comment that carries a block", async () => {
        const target = mountCards([{ comment: blockedBobsComment }]);
        const card = cardOf(target, blockedBobsComment.id!);
        await openMenu(card);
        choose(card, "Report comment");
        await settle();

        expect(reportDialog.target).toMatchObject({ authorId: BOB, authorBlocked: true });
    });

    it("decides from the comment alone, not from another comment in the thread", async () => {
        const target = mountCards([{ comment: evesComment }, { comment: blockedBobsComment }]);

        await openMenu(cardOf(target, evesComment.id!));
        expect(menuTexts(cardOf(target, evesComment.id!))).toEqual(["Report comment", "Block user"]);
    });
});
