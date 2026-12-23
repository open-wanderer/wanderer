import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block, ViewerBlock } from "#lib/models/block.ts";
import type { Follow } from "#lib/models/follow.ts";
import type { Profile } from "#lib/models/profile.ts";
import { blockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
import { BlockLimitError, blocks_create } from "#lib/stores/block_store.ts";
import { follows_create, follows_delete } from "#lib/stores/follow_store.ts";
import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { unblockUser } from "#lib/util/block_util.ts";
import { refreshAll } from "$app/navigation";
import ReportHost from "../report/report_host.svelte";
import ProfileBlockActions from "./profile_block_actions.svelte";

vi.mock("$app/navigation", () => ({
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: { params: {}, url: new URL("https://wanderer.test/profile/@hiker@remote.example") },
}));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/follow_store.ts", () => ({
    follows_create: vi.fn(() => Promise.resolve()),
    follows_delete: vi.fn(() => Promise.resolve()),
}));
vi.mock("#lib/util/block_util.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/util/block_util.ts")>()),
    unblockUser: vi.fn(() => Promise.resolve()),
}));
vi.mock("#lib/stores/block_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/block_store.ts")>()),
    blocks_create: vi.fn(() => Promise.resolve({})),
}));

const mounted: ReturnType<typeof mount>[] = [];

const profile: Profile = {
    id: "aaaaaaaaaaaaaaa",
    username: "Hiker",
    preferredUsername: "hiker",
    acct: "hiker@remote.example",
    bio: "",
    followers: 0,
    following: 0,
    uri: "https://remote.example/users/hiker",
    icon: "",
    createdAt: "2026-01-01T00:00:00Z",
};

const existingBlock: ViewerBlock = { id: "bbbbbbbbbbbbbbb", created: "2026-12-01 10:00:00.000Z" };

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });

    // jsdom has neither dialog.showModal nor dialog.close.
    HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
        this.setAttribute("open", "");
    };
    HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
        this.removeAttribute("open");
        this.dispatchEvent(new Event("close"));
    };
    // The menu uses fly transitions, which need the Web Animations API.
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
});

afterEach(async () => {
    closeReport();
    blockDialog.pendingActorId = null;
    vi.unstubAllGlobals();
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.clearAllMocks();
});

type Props = {
    follow?: Follow | null;
    block?: ViewerBlock | null;
    user?: { actor?: string } | null;
    isOwnProfile?: boolean;
    reportable?: boolean;
};

function mountActions(props: Props = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(
        mount(ProfileBlockActions, {
            target,
            props: {
                profile,
                follow: null,
                block: null,
                user: { actor: "ccccccccccccccc" },
                isOwnProfile: false,
                reportable: true,
                ...props,
            },
        }),
        mount(ReportHost, { target }),
    );
    flushSync();
    return target;
}

function deferred<T>() {
    let resolve!: (value: T) => void;
    let reject!: (reason?: unknown) => void;
    const promise = new Promise<T>((res, rej) => {
        resolve = res;
        reject = rej;
    });
    return { promise, resolve, reject };
}

async function settle() {
    for (let i = 0; i < 5; i++) await tick();
}

const trigger = (target: HTMLElement) =>
    target.querySelector<HTMLButtonElement>('button[aria-haspopup="menu"]')!;
// The block or unblock item is the last one of the menu.
const menuItem = (target: HTMLElement) => [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')].at(-1)!;
const menuItemNamed = (target: HTMLElement, name: string) =>
    [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')].find((item) => item.textContent?.trim() === name)!;
const dialog = (target: HTMLElement) => target.querySelector<HTMLDialogElement>("dialog")!;
const dialogButton = (target: HTMLElement, name: string) =>
    [...dialog(target).querySelectorAll<HTMLButtonElement>("button")].find(
        (candidate) => candidate.textContent?.trim() === name,
    )!;

async function openMenu(target: HTMLElement) {
    trigger(target).click();
    await settle();
}

async function startBlock(target: HTMLElement) {
    await openMenu(target);
    menuItem(target).click();
    await settle();
}

describe("visibility", () => {
    it("renders nothing for a signed-out viewer", () => {
        const target = mountActions({ user: null });
        expect(trigger(target)).toBeNull();
        expect(target.querySelector("button")).toBeNull();
    });

    it("renders nothing on the viewer's own profile", () => {
        const target = mountActions({ isOwnProfile: true });
        expect(trigger(target)).toBeNull();
    });

    it("shows Follow next to the trigger while the user is not blocked", () => {
        const target = mountActions();
        const labels = [...target.querySelectorAll("button")].map((b) => b.textContent?.trim());
        expect(labels).toContain("Follow");
        expect(trigger(target)).not.toBeNull();
    });

    it("hides Follow while a block exists", () => {
        const target = mountActions({ block: existingBlock });
        const labels = [...target.querySelectorAll("button")].map((b) => b.textContent?.trim());
        expect(labels).not.toContain("Follow");
        expect(labels).not.toContain("Following");
        expect(trigger(target)).not.toBeNull();
    });
});

describe("overflow menu", () => {
    it("exposes its label, popup type and expanded state on the trigger", async () => {
        const target = mountActions();
        expect(trigger(target).getAttribute("aria-label")).toBe("Open actions menu");
        expect(trigger(target).getAttribute("aria-expanded")).toBe("false");
        await openMenu(target);
        expect(trigger(target).getAttribute("aria-expanded")).toBe("true");
    });

    it("offers Report profile and Block user when there is no block, without the handle and without a separator", async () => {
        const target = mountActions();
        await openMenu(target);
        const items = target.querySelectorAll('[role="menuitem"]');
        expect(items).toHaveLength(2);
        expect(items[0].textContent?.trim()).toBe("Report profile");
        expect(items[0].querySelector("i.fa-flag")).not.toBeNull();
        expect(items[1].textContent?.trim()).toBe("Block user");
        expect(items[1].textContent).not.toContain(profile.acct);
        expect(items[1].querySelector("i.fa-ban")).not.toBeNull();
        expect(target.querySelector('[role="separator"]')).toBeNull();
    });

    it("offers Report profile and Unblock user while the block holds", async () => {
        const target = mountActions({ block: existingBlock });
        await openMenu(target);
        const items = target.querySelectorAll('[role="menuitem"]');
        expect(items).toHaveLength(2);
        expect(items[0].textContent?.trim()).toBe("Report profile");
        expect(items[1].textContent?.trim()).toBe("Unblock user");
        expect(items[1].querySelector("i.fa-unlock")).not.toBeNull();
        expect(target.querySelector('[role="separator"]')).toBeNull();
    });

    it("keeps only the block item for an actor that cannot be reported", async () => {
        const target = mountActions({ reportable: false });
        await openMenu(target);
        const items = target.querySelectorAll('[role="menuitem"]');
        expect(items).toHaveLength(1);
        expect(items[0].textContent?.trim()).toBe("Block user");
    });

    it("keeps only the unblock item for an actor that cannot be reported while blocked", async () => {
        const target = mountActions({ reportable: false, block: existingBlock });
        await openMenu(target);
        const items = target.querySelectorAll('[role="menuitem"]');
        expect(items).toHaveLength(1);
        expect(items[0].textContent?.trim()).toBe("Unblock user");
    });
});

describe("block dialog", () => {
    it("names the user in the title and lists the four effects", async () => {
        const target = mountActions();
        await startBlock(target);
        expect(dialog(target).hasAttribute("open")).toBe(true);
        expect(dialog(target).querySelector("h3")?.textContent).toContain(`Block ${profile.acct}?`);
        expect(dialog(target).querySelectorAll("ul li")).toHaveLength(4);
    });

    it("styles Block user as the primary button and Don't block user as the secondary one", async () => {
        const target = mountActions();
        await startBlock(target);
        expect(dialogButton(target, "Block user").classList.contains("btn-primary")).toBe(true);
        expect(dialogButton(target, "Block user").classList.contains("btn-danger")).toBe(false);
        expect(dialogButton(target, "Don't block user").classList.contains("btn-secondary")).toBe(true);
    });

    it("focuses Don't block user first", async () => {
        const target = mountActions();
        await startBlock(target);
        expect(document.activeElement).toBe(dialogButton(target, "Don't block user"));
    });

    it("sends no request and returns focus to the trigger when denied", async () => {
        const target = mountActions();
        await startBlock(target);
        dialogButton(target, "Don't block user").click();
        await settle();
        expect(blocks_create).not.toHaveBeenCalled();
        expect(document.activeElement).toBe(trigger(target));
    });
});

describe("blocking", () => {
    it("creates the block once, stays busy while pending and reloads the page data afterwards", async () => {
        const pending = deferred<Block>();
        vi.mocked(blocks_create).mockReturnValueOnce(pending.promise);
        const target = mountActions();
        await startBlock(target);

        dialogButton(target, "Block user").click();
        await settle();

        expect(blocks_create).toHaveBeenCalledTimes(1);
        expect(blocks_create).toHaveBeenCalledWith(profile.id);
        expect(trigger(target).disabled).toBe(true);
        expect(target.querySelector('[aria-busy="true"]')).not.toBeNull();
        const follow = [...target.querySelectorAll("button")].find((b) => b.textContent?.trim() === "Follow")!;
        expect(follow.disabled).toBe(true);
        expect(refreshAll).not.toHaveBeenCalled();

        pending.resolve({} as Block);
        await settle();
        expect(refreshAll).toHaveBeenCalledTimes(1);
        expect(blocks_create).toHaveBeenCalledTimes(1);
    });

    it("moves focus to the notice heading after the page switched", async () => {
        vi.mocked(refreshAll).mockImplementationOnce(async () => {
            document.body.insertAdjacentHTML(
                "beforeend",
                '<section data-blocked-notice><h2 tabindex="-1">You blocked this user</h2></section>',
            );
        });
        const target = mountActions();
        await startBlock(target);
        dialogButton(target, "Block user").click();
        await settle();
        expect(document.activeElement).toBe(document.querySelector("[data-blocked-notice] h2"));
    });

    it("shows the limit toast with the localized limit for 6000 ms when the cap is reached", async () => {
        vi.mocked(blocks_create).mockRejectedValueOnce(new BlockLimitError());
        const target = mountActions();
        await startBlock(target);
        dialogButton(target, "Block user").click();
        await settle();

        expect(show_toast).toHaveBeenCalledTimes(1);
        const [toast, duration] = vi.mocked(show_toast).mock.calls[0];
        expect(toast).toMatchObject({ type: "error" });
        expect(toast.text).toContain("2,000");
        expect(duration).toBe(6000);
        expect(refreshAll).not.toHaveBeenCalled();
    });

    it("shows the generic error toast for any other failure and keeps the item label", async () => {
        vi.mocked(blocks_create).mockRejectedValueOnce(new Error("boom"));
        const target = mountActions();
        await startBlock(target);
        dialogButton(target, "Block user").click();
        await settle();

        expect(show_toast).toHaveBeenCalledWith(
            expect.objectContaining({ type: "error", text: messages["error-blocking-user"] }),
        );
        expect(trigger(target).disabled).toBe(false);
        expect(document.activeElement).toBe(trigger(target));
        await openMenu(target);
        expect(menuItem(target).textContent?.trim()).toBe("Block user");
    });
});

describe("following", () => {
    const followButton = (target: HTMLElement, name: string) =>
        [...target.querySelectorAll("button")].find((b) => b.textContent?.trim() === name)!;

    it("follows and reloads the page data without a toast", async () => {
        const target = mountActions();
        followButton(target, "Follow").click();
        await settle();

        expect(follows_create).toHaveBeenCalledExactlyOnceWith(profile.id);
        expect(refreshAll).toHaveBeenCalledTimes(1);
        expect(show_toast).not.toHaveBeenCalled();
    });

    it.each([
        ["follow", null, follows_create, "Follow"],
        ["unfollow", { id: "fffffffffffffff", status: "accepted" } as Follow, follows_delete, "Following"],
    ] as const)("shows the error toast and frees the button when %s fails", async (_, follow, request, label) => {
        vi.mocked(request).mockRejectedValueOnce(new Error("boom"));
        const target = mountActions({ follow });

        followButton(target, label).click();
        await settle();

        expect(show_toast).toHaveBeenCalledExactlyOnceWith(
            expect.objectContaining({ type: "error", text: messages["error-updating-follow"] }),
        );
        expect(refreshAll).not.toHaveBeenCalled();
        expect(followButton(target, label).disabled).toBe(false);
        expect(trigger(target).disabled).toBe(false);
    });
});

describe("unblocking", () => {
    it("removes the block without a dialog", async () => {
        const target = mountActions({ block: existingBlock });
        await openMenu(target);
        menuItem(target).click();
        await settle();

        expect(target.querySelector("dialog[open]")).toBeNull();
        expect(unblockUser).toHaveBeenCalledTimes(1);
        expect(unblockUser).toHaveBeenCalledWith(existingBlock, profile.acct);
    });

    it("moves focus to the profile name heading on success", async () => {
        document.body.insertAdjacentHTML("beforeend", '<h4 id="profile-name-heading" tabindex="-1">Hiker</h4>');
        const target = mountActions({ block: existingBlock });
        await openMenu(target);
        menuItem(target).click();
        await settle();
        expect(document.activeElement).toBe(document.getElementById("profile-name-heading"));
    });

    it("shows the unblock error toast when the request fails", async () => {
        vi.mocked(unblockUser).mockRejectedValueOnce(new Error("boom"));
        const target = mountActions({ block: existingBlock });
        await openMenu(target);
        menuItem(target).click();
        await settle();

        expect(show_toast).toHaveBeenCalledWith(
            expect.objectContaining({ type: "error", text: messages["error-unblocking-user"] }),
        );
        expect(trigger(target).disabled).toBe(false);
    });
});

describe("reporting", () => {
    const reportDialogElement = (target: HTMLElement) =>
        target.querySelector<HTMLDialogElement>('dialog[id$="-report-dialog"]')!;
    const reportButton = (target: HTMLElement, name: string) =>
        [...reportDialogElement(target).querySelectorAll<HTMLButtonElement>("button")].find(
            (b) => b.textContent?.trim() === name,
        )!;

    async function startReport(target: HTMLElement) {
        await openMenu(target);
        menuItemNamed(target, "Report profile").click();
        await settle();
    }

    it.each([
        ["not blocked", null, false],
        ["blocked", existingBlock, true],
    ])("opens the report dialog for the profile while %s", async (_name, block, authorBlocked) => {
        const target = mountActions({ block });
        await startReport(target);

        expect(reportDialog.target).toMatchObject({
            kind: "actor",
            id: profile.id,
            title: "Hiker",
            acct: profile.acct,
            authorId: profile.id,
            authorBlocked,
        });
        expect(reportDialogElement(target).hasAttribute("open")).toBe(true);
        expect(reportDialogElement(target).querySelector("h3")?.textContent?.trim()).toBe("Report profile");
        expect(reportDialogElement(target).textContent).toContain(profile.acct);
        expect(target.querySelector('dialog[open]:not([id$="-report-dialog"])')).toBeNull();
    });

    it("gives focus back to the trigger when the dialog is cancelled", async () => {
        const target = mountActions();
        await startReport(target);

        reportButton(target, "Cancel").click();
        await settle();

        expect(document.activeElement).toBe(trigger(target));
    });

    describe("after the report was sent", () => {
        function stubReportAndBlock(blockStatus = 200) {
            const fetch = vi.fn(async (_url: RequestInfo | URL, _init?: RequestInit) =>
                Response.json({ id: "r" }, { status: 200 }),
            );
            vi.stubGlobal("fetch", fetch);
            vi.mocked(blocks_create).mockImplementation(async () =>
                blockStatus === 200 ? ({ id: "bbbbbbbbbbbbbbb" } as Block) : Promise.reject(new Error("boom")),
            );
            return fetch;
        }

        async function sendReport(target: HTMLElement) {
            await startReport(target);
            reportDialogElement(target).querySelector<HTMLInputElement>("input[type=radio]")!.click();
            const comment = reportDialogElement(target).querySelector("textarea")!;
            comment.value = "Spam";
            comment.dispatchEvent(new Event("input", { bubbles: true }));
            flushSync();
            reportButton(target, "Send report").click();
            await vi.waitFor(() => expect(reportDialogElement(target).querySelector("h3")?.textContent?.trim()).toBe("Report sent"));
            await settle();
        }

        it("offers Block user after the report of a profile that is not blocked", async () => {
            stubReportAndBlock();
            const target = mountActions();
            await sendReport(target);

            expect(reportButton(target, "Block user")).toBeDefined();
        });

        it("leaves Block user out after the report of a profile that is blocked", async () => {
            stubReportAndBlock();
            const target = mountActions({ block: existingBlock });
            await sendReport(target);

            const labels = [...reportDialogElement(target).querySelectorAll("button")].map((b) => b.textContent?.trim());
            expect(labels).toContain("Done");
            expect(labels).not.toContain("Block user");
        });

        it("refreshes the page data once and focuses the notice heading after Block user", async () => {
            stubReportAndBlock();
            vi.mocked(refreshAll).mockImplementationOnce(async () => {
                document.body.insertAdjacentHTML(
                    "beforeend",
                    '<section data-blocked-notice><h2 tabindex="-1">You blocked this user</h2></section>',
                );
            });
            const target = mountActions();
            await sendReport(target);

            reportButton(target, "Block user").click();
            await vi.waitFor(() => expect(refreshAll).toHaveBeenCalledTimes(1));
            await settle();

            expect(blocks_create).toHaveBeenCalledExactlyOnceWith(profile.id);
            expect(document.activeElement).toBe(document.querySelector("[data-blocked-notice] h2"));
            expect(show_toast).not.toHaveBeenCalled();
        });

        it("holds back Follow and the menu while the block runs", async () => {
            stubReportAndBlock();
            const pending = deferred<Block>();
            vi.mocked(blocks_create).mockReset();
            vi.mocked(blocks_create).mockReturnValueOnce(pending.promise);
            const target = mountActions();
            await sendReport(target);

            reportButton(target, "Block user").click();
            await settle();

            const follow = [...target.querySelectorAll("button")].find((b) => b.textContent?.trim() === "Follow")!;
            expect(follow.disabled).toBe(true);
            expect(trigger(target).disabled).toBe(true);
            expect(refreshAll).not.toHaveBeenCalled();

            pending.resolve({} as Block);
            await vi.waitFor(() => expect(refreshAll).toHaveBeenCalledTimes(1));
            await settle();
            expect(follow.disabled).toBe(false);
        });
    });
});
