import { createRawSnippet, flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import BlockedGate from "./blocked_gate.svelte";
import Harness, { type BlockedGateHarnessApi } from "./blocked_gate_harness.svelte";

vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.clearAllMocks();
    vi.restoreAllMocks();
});

const children = createRawSnippet(() => ({
    render: () => `<div data-testid="record">Record content</div>`,
}));

type Props = {
    blocked?: boolean;
    acct?: string;
    kind?: "profile" | "trail" | "list";
    onunblock?: () => Promise<void>;
    onreveal?: () => Promise<void>;
    onhide?: () => void;
};

function mountGate(props: Props = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    const component = mount(BlockedGate, {
        target,
        props: {
            blocked: true,
            acct: "author@remote.example",
            kind: "trail",
            onunblock: vi.fn(() => Promise.resolve()),
            children,
            ...props,
        },
    });
    mounted.push(component);
    flushSync();
    return { target, component };
}

function deferred() {
    let resolve!: () => void;
    let reject!: (reason?: unknown) => void;
    const promise = new Promise<void>((res, rej) => {
        resolve = res;
        reject = rej;
    });
    return { promise, resolve, reject };
}

function button(target: HTMLElement, name: string) {
    const found = [...target.querySelectorAll<HTMLButtonElement>("button")].find(
        (candidate) => candidate.textContent?.trim() === name,
    );
    if (!found) throw new Error(`no button named ${name}`);
    return found;
}

const record = (target: HTMLElement) => target.querySelector('[data-testid="record"]');

async function settle() {
    await tick();
    await tick();
}

describe("BlockedGate", () => {
    it("renders only the children when the author is not blocked", () => {
        const { target } = mountGate({ blocked: false });

        expect(record(target)).not.toBeNull();
        expect(target.querySelector("section")).toBeNull();
        expect(target.textContent).not.toContain("You blocked this user");
    });

    it.each([
        ["profile", "Their profile, trails and statistics are hidden from you."],
        ["trail", "This trail was created by a user you blocked."],
        ["list", "This list was created by a user you blocked."],
    ] as const)("shows the %s notice and mounts no record content", (kind, body) => {
        const { target } = mountGate({ kind });

        const section = target.querySelector("section")!;
        const heading = section.querySelector("h2")!;
        expect(heading.textContent?.trim()).toBe("You blocked this user");
        expect(section.getAttribute("aria-labelledby")).toBe(heading.id);
        expect(heading.getAttribute("tabindex")).toBe("-1");
        expect(section.hasAttribute("data-blocked-notice")).toBe(true);
        expect(section.textContent).toContain(body);
        expect(section.textContent).toContain("author@remote.example");
        expect(button(target, "Unblock user")).toBeTruthy();
        expect(button(target, "Show anyway")).toBeTruthy();
        expect(record(target)).toBeNull();
    });

    it("renders a handle as text, never as markup", () => {
        const { target } = mountGate({ acct: "<img src=x onerror=alert(1)>@evil.example" });

        expect(target.querySelector("img")).toBeNull();
        expect(target.textContent).toContain("<img src=x onerror=alert(1)>@evil.example");
    });

    describe("show-anyway", () => {
        it("keeps the notice and busies the button while onreveal runs, then reveals under the bar", async () => {
            const pending = deferred();
            const onreveal = vi.fn(() => pending.promise);
            const { target } = mountGate({ onreveal });

            button(target, "Show anyway").click();
            await tick();

            const busy = button(target, "Show anyway");
            expect(onreveal).toHaveBeenCalledOnce();
            expect(busy.disabled).toBe(true);
            expect(busy.getAttribute("aria-busy")).toBe("true");
            expect(target.querySelector("section")).not.toBeNull();
            expect(record(target)).toBeNull();

            pending.resolve();
            await settle();

            expect(target.querySelector("section")).toBeNull();
            expect(record(target)).not.toBeNull();
            expect(target.textContent).toContain("You blocked this user. Their content is shown for now.");
            expect(document.activeElement).toBe(button(target, "Hide content again"));
            expect(show_toast).not.toHaveBeenCalled();
        });

        it("keeps the notice, shows the error toast and re-enables the button when onreveal fails", async () => {
            const pending = deferred();
            const { target } = mountGate({ onreveal: () => pending.promise });

            button(target, "Show anyway").click();
            await tick();
            pending.reject(new Error("network"));
            await settle();

            const again = button(target, "Show anyway");
            expect(again.disabled).toBe(false);
            expect(again.getAttribute("aria-busy")).toBe("false");
            expect(target.querySelector("section")).not.toBeNull();
            expect(record(target)).toBeNull();
            expect(show_toast).toHaveBeenCalledOnce();
            expect(show_toast).toHaveBeenCalledWith({
                type: "error",
                icon: "close",
                text: "The content could not be loaded. Please try again.",
            });
        });

        it("reveals at once without onreveal", async () => {
            const { target } = mountGate();

            button(target, "Show anyway").click();
            await settle();

            expect(record(target)).not.toBeNull();
            expect(document.activeElement).toBe(button(target, "Hide content again"));
        });
    });

    it("hides the content again, calls onhide and focuses the notice heading", async () => {
        const onhide = vi.fn();
        const { target } = mountGate({ onhide });
        button(target, "Show anyway").click();
        await settle();

        button(target, "Hide content again").click();
        await settle();

        expect(onhide).toHaveBeenCalledOnce();
        expect(record(target)).toBeNull();
        const heading = target.querySelector("h2")!;
        expect(heading.textContent?.trim()).toBe("You blocked this user");
        expect(document.activeElement).toBe(heading);
    });

    it("calls onunblock from the notice and from the reveal bar", async () => {
        const onunblock = vi.fn(() => Promise.resolve());
        const { target } = mountGate({ onunblock });

        button(target, "Unblock user").click();
        await settle();
        expect(onunblock).toHaveBeenCalledTimes(1);

        button(target, "Show anyway").click();
        await settle();
        button(target, "Unblock user").click();
        await settle();
        expect(onunblock).toHaveBeenCalledTimes(2);
    });

    it("recovers when onunblock rejects", async () => {
        const onunblock = vi.fn(() => Promise.reject(new Error("failed")));
        const { target } = mountGate({ onunblock });

        button(target, "Unblock user").click();
        await settle();

        expect(button(target, "Unblock user").disabled).toBe(false);
    });

    it("drops the notice when the author is no longer blocked and starts over when blocked again", async () => {
        const api = {} as BlockedGateHarnessApi;
        const target = document.createElement("div");
        document.body.append(target);
        mounted.push(mount(Harness, { target, props: { api } }));
        flushSync();
        button(target, "Show anyway").click();
        await settle();
        expect(record(target)).not.toBeNull();

        api.setBlocked(false);
        await settle();
        expect(record(target)).not.toBeNull();
        expect(target.querySelector("section")).toBeNull();

        api.setBlocked(true);
        await settle();
        expect(target.querySelector("section")).not.toBeNull();
        expect(record(target)).toBeNull();
    });

    it("persists nothing and starts unrevealed on a new mount", async () => {
        const local = vi.spyOn(Storage.prototype, "setItem");
        const cookie = vi.spyOn(document, "cookie", "set");
        const href = window.location.href;
        const first = mountGate();

        button(first.target, "Show anyway").click();
        await settle();
        expect(record(first.target)).not.toBeNull();

        expect(local).not.toHaveBeenCalled();
        expect(cookie).not.toHaveBeenCalled();
        expect(window.location.href).toBe(href);

        const second = mountGate();
        expect(record(second.target)).toBeNull();
        expect(second.target.querySelector("section")).not.toBeNull();
    });
});
