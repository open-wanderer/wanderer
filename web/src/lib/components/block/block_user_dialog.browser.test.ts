import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import { closeBlockDialog, confirmBlock, type BlockRequest } from "#lib/stores/block_dialog_store.svelte.ts";
import { BlockLimitError, blocks_create } from "#lib/stores/block_store.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import ReportHost from "../report/report_host.svelte";

const navigation = vi.hoisted(() => ({ handlers: [] as Array<(event: unknown) => void> }));

vi.mock("$app/navigation", () => ({
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn((handler: (event: unknown) => void) => {
        navigation.handlers.push(handler);
    }),
}));
vi.mock("$app/state", () => ({ page: { params: {}, url: new URL("https://wanderer.test/") } }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/block_store.ts", async (importOriginal) => ({
    ...(await importOriginal<typeof import("#lib/stores/block_store.ts")>()),
    blocks_create: vi.fn(),
}));

const ACTOR = "aaaaaaaaaaaaaaa";
const row = { id: "bbbbbbbbbbbbbbb", blocker: "ccccccccccccccc", blocked: ACTOR } as Block;
const mounted: ReturnType<typeof mount>[] = [];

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
});

beforeEach(() => {
    window.scrollTo = vi.fn() as unknown as typeof window.scrollTo;
    navigation.handlers.length = 0;
    vi.mocked(blocks_create).mockResolvedValue(row);
});

afterEach(async () => {
    closeBlockDialog();
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.resetAllMocks();
});

async function settle() {
    for (let i = 0; i < 6; i++) await tick();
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

function opener(label = "Open actions menu") {
    const button = document.createElement("button");
    button.setAttribute("aria-label", label);
    document.body.append(button);
    button.focus();
    return button;
}

async function ask(extra: Partial<BlockRequest> = {}) {
    if (!mounted.length) {
        const target = document.createElement("div");
        document.body.append(target);
        mounted.push(mount(ReportHost, { target }));
    }
    confirmBlock({ actorId: ACTOR, acct: "bob@wanderer.test", ...extra });
    flushSync();
    await settle();
}

const dialogs = () => [...document.querySelectorAll<HTMLDialogElement>("dialog")];
const dialog = () => document.querySelector<HTMLDialogElement>("dialog[open]")!;
const button = (name: string) =>
    [...dialog().querySelectorAll<HTMLButtonElement>("button")].find((b) => b.textContent?.trim() === name)!;

async function confirm() {
    button("Block user").click();
    await settle();
}

describe("the confirmation", () => {
    it("names the user in the title and lists the four effects after the lead", async () => {
        await ask();

        expect(dialog().querySelector("h3")?.textContent?.trim()).toBe("Block bob@wanderer.test?");
        expect(dialog().textContent).toContain("Blocking bob@wanderer.test has these effects:");
        const items = [...dialog().querySelectorAll("ul li")].map((li) => li.textContent?.trim());
        expect(items).toEqual([
            messages["block-effect-hidden"],
            messages["block-effect-follows"],
            messages["block-effect-shares"],
            messages["block-effect-private"],
        ]);
    });

    it("styles Block user as the primary button and Don't block user as the secondary one", async () => {
        await ask();

        expect(button("Block user").classList.contains("btn-primary")).toBe(true);
        expect(button("Don't block user").classList.contains("btn-secondary")).toBe(true);
    });

    it("focuses Don't block user and sends nothing when it is activated", async () => {
        const trigger = opener();
        await ask({ returnFocus: trigger });

        expect(document.activeElement).toBe(button("Don't block user"));
        (document.activeElement as HTMLElement).click();
        await settle();

        expect(dialogs().some((d) => d.open)).toBe(false);
        expect(blocks_create).not.toHaveBeenCalled();
        expect(document.activeElement).toBe(trigger);
    });

    it("returns focus to the opener on Escape", async () => {
        const trigger = opener();
        await ask({ returnFocus: trigger });

        const open = dialog();
        open.removeAttribute("open");
        open.dispatchEvent(new Event("close"));
        await settle();

        expect(blocks_create).not.toHaveBeenCalled();
        expect(document.activeElement).toBe(trigger);
    });

    it("takes the focused element as the opener when none is given", async () => {
        const trigger = opener();
        await ask();

        button("Don't block user").click();
        await settle();

        expect(document.activeElement).toBe(trigger);
    });

    it("renders markup in a handle as text", async () => {
        await ask({ acct: '<img src=x onerror="window.__pwned = 1">@a.test' });

        expect(dialog().querySelector("img")).toBeNull();
        expect(dialog().querySelector("h3")?.textContent).toContain("<img src=x");
        expect((window as unknown as { __pwned?: number }).__pwned).toBeUndefined();
    });

    it("lets a long handle break inside the lead", async () => {
        await ask({ acct: `${"a".repeat(80)}@wanderer.test` });

        const lead = [...dialog().querySelectorAll("p")].find((p) => p.textContent?.includes("has these effects"))!;
        expect(lead.classList.contains("wrap-anywhere")).toBe(true);
    });
});

describe("hosting", () => {
    it("holds one dialog however often a menu asks", async () => {
        await ask();
        await ask({ acct: "carol@wanderer.test" });
        await ask({ acct: "dave@wanderer.test" });

        expect(dialogs()).toHaveLength(1);
        expect(dialog().querySelector("h3")?.textContent?.trim()).toBe("Block dave@wanderer.test?");
    });

    it("closes with a navigation and sends nothing", async () => {
        await ask();

        navigation.handlers.forEach((handler) => handler({}));
        await settle();

        expect(dialogs()).toHaveLength(0);
        expect(blocks_create).not.toHaveBeenCalled();
    });
});

describe("confirming", () => {
    it("closes first, sends one request and then calls onblocked once with the row", async () => {
        const order: string[] = [];
        const pending = deferred<Block>();
        vi.mocked(blocks_create).mockImplementationOnce(() => {
            order.push(dialogs().some((d) => d.open) ? "request while open" : "request");
            return pending.promise;
        });
        const onblocked = vi.fn(() => {
            order.push("onblocked");
        });
        await ask({ onblocked });

        await confirm();
        expect(onblocked).not.toHaveBeenCalled();
        pending.resolve(row);
        await settle();

        expect(blocks_create).toHaveBeenCalledExactlyOnceWith(ACTOR);
        expect(onblocked).toHaveBeenCalledExactlyOnceWith(row);
        expect(order).toEqual(["request", "onblocked"]);
        expect(show_toast).not.toHaveBeenCalled();
    });

    it("shows the blocked toast for five seconds when the surface passes no step", async () => {
        await ask();

        await confirm();

        expect(show_toast).toHaveBeenCalledExactlyOnceWith(
            { type: "success", icon: "check", text: "Blocked bob@wanderer.test. You no longer see their content." },
            5000,
        );
    });

    it("treats a block that already exists as a success", async () => {
        vi.mocked(blocks_create).mockResolvedValueOnce({ ...row, id: "existing0000000" });
        const onblocked = vi.fn();
        await ask({ onblocked });

        await confirm();

        expect(onblocked).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ id: "existing0000000" }));
    });

    it("does not report a failed block when the surface's own step throws", async () => {
        const error = vi.spyOn(console, "error").mockImplementation(() => {});
        const onblocked = vi.fn(() => Promise.reject(new Error("refresh failed")));
        await ask({ onblocked });

        await confirm();

        expect(onblocked).toHaveBeenCalledTimes(1);
        expect(show_toast).not.toHaveBeenCalled();
        error.mockRestore();
    });

    it("sends one request when asked again while one runs", async () => {
        const pending = deferred<Block>();
        vi.mocked(blocks_create).mockReturnValueOnce(pending.promise);
        await ask();
        await confirm();

        await ask();
        await confirm();
        pending.resolve(row);
        await settle();

        expect(blocks_create).toHaveBeenCalledTimes(1);
        expect(show_toast).toHaveBeenCalledTimes(1);
    });

    it("shows the error toast, skips onblocked and focuses the opener after a failure", async () => {
        vi.mocked(blocks_create).mockRejectedValueOnce(new Error("boom"));
        const onblocked = vi.fn();
        const trigger = opener();
        await ask({ onblocked, returnFocus: trigger });

        await confirm();

        expect(show_toast).toHaveBeenCalledExactlyOnceWith(
            expect.objectContaining({ type: "error", text: messages["error-blocking-user"] }),
        );
        expect(onblocked).not.toHaveBeenCalled();
        expect(document.activeElement).toBe(trigger);
    });

    it("shows the limit toast with the localized limit for 6000 ms at the cap", async () => {
        vi.mocked(blocks_create).mockRejectedValueOnce(new BlockLimitError());
        const onblocked = vi.fn();
        await ask({ onblocked });

        await confirm();

        const [toast, duration] = vi.mocked(show_toast).mock.calls[0];
        expect(toast).toMatchObject({ type: "error" });
        expect(toast.text).toContain("2,000");
        expect(duration).toBe(6000);
        expect(onblocked).not.toHaveBeenCalled();
    });

    it("does not focus an opener that is gone or disabled", async () => {
        vi.mocked(blocks_create).mockRejectedValue(new Error("boom"));
        const gone = opener("Gone");
        await ask({ returnFocus: gone });
        gone.remove();
        await confirm();
        expect(document.activeElement).toBe(document.body);

        const disabled = opener("Disabled");
        disabled.disabled = true;
        await ask({ returnFocus: disabled });
        await confirm();
        expect(document.activeElement).not.toBe(disabled);
    });
});
