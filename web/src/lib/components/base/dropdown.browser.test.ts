import { createRawSnippet, flushSync, mount, tick, unmount } from "svelte";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import Dropdown, { type DropdownItem } from "./dropdown.svelte";

const items: DropdownItem[] = [
    { text: "First", value: "first" },
    { separator: true, text: "", value: "" },
    { text: "Second", value: "second" },
    { text: "Third", value: "third" },
];

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    // The menu uses fly transitions, which need the Web Animations API; jsdom has none,
    // so every animation finishes as soon as a handler is attached.
    Element.prototype.animate = vi.fn(() => ({
        cancel: vi.fn(),
        finish: vi.fn(),
        finished: Promise.resolve(),
        set onfinish(handler: (() => void) | null) {
            if (handler) queueMicrotask(handler);
        },
    })) as unknown as typeof Element.prototype.animate;
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.restoreAllMocks();
});

function mountDropdown(props: Record<string, unknown> = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(Dropdown, { target, props: { items, ...props } }));
    flushSync();
    return target;
}

async function open(target: HTMLElement) {
    target.querySelector<HTMLButtonElement>(".dropdown-toggle button")!.click();
    await tick();
    await tick();
}

// A pointer click carries detail 1, whereas HTMLElement.click() and Enter or
// Space on a button produce detail 0.
async function mouseOpen(target: HTMLElement) {
    const trigger = target.querySelector<HTMLButtonElement>(".dropdown-toggle button")!;
    trigger.focus();
    trigger.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }));
    await tick();
    await tick();
    return trigger;
}

function menuItems(target: HTMLElement) {
    return [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')];
}

function press(element: Element, key: string) {
    element.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true, cancelable: true }));
    flushSync();
}

describe("Dropdown keyboard support", () => {
    it("opens a menu whose items are focusable menuitems and focuses the first", async () => {
        const target = mountDropdown();
        await open(target);

        const menu = target.querySelector("ul")!;
        expect(menu.getAttribute("role")).toBe("menu");
        const entries = menuItems(target);
        expect(entries.map((entry) => entry.textContent?.trim())).toEqual(["First", "Second", "Third"]);
        expect(entries.every((entry) => entry.getAttribute("tabindex") === "-1")).toBe(true);
        expect(menu.querySelectorAll('[role="separator"]')).toHaveLength(1);
        expect(document.activeElement).toBe(entries[0]);
    });

    it("keeps the focus on the trigger when a pointer opens the menu", async () => {
        const target = mountDropdown();
        const trigger = await mouseOpen(target);

        expect(menuItems(target)).toHaveLength(3);
        expect(document.activeElement).toBe(trigger);
        expect(menuItems(target).some((entry) => entry === document.activeElement)).toBe(false);
    });

    it("moves into the menu with ArrowDown and ArrowUp after a pointer open", async () => {
        const target = mountDropdown();
        const trigger = await mouseOpen(target);
        const [first, , third] = menuItems(target);

        press(trigger, "ArrowDown");
        expect(document.activeElement).toBe(first);

        trigger.focus();
        press(trigger, "ArrowUp");
        expect(document.activeElement).toBe(third);
    });

    it("leaves the arrow keys alone while the menu is closed or focus is elsewhere", async () => {
        const target = mountDropdown();
        const trigger = target.querySelector<HTMLButtonElement>(".dropdown-toggle button")!;
        trigger.focus();
        const closed = new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true, cancelable: true });
        trigger.dispatchEvent(closed);
        expect(closed.defaultPrevented).toBe(false);

        await mouseOpen(target);
        const outside = document.createElement("button");
        document.body.append(outside);
        outside.focus();
        const event = new KeyboardEvent("keydown", { key: "ArrowDown", bubbles: true, cancelable: true });
        outside.dispatchEvent(event);
        expect(event.defaultPrevented).toBe(false);
        expect(document.activeElement).toBe(outside);
    });

    it("focuses items without scrolling the page", async () => {
        const focus = vi.spyOn(HTMLElement.prototype, "focus");
        const target = mountDropdown();
        await open(target);

        const entries = menuItems(target);
        const call = focus.mock.instances.findIndex((instance) => instance === entries[0]);
        expect(call).toBeGreaterThanOrEqual(0);
        expect(focus.mock.calls[call][0]).toEqual({ preventScroll: true });
    });

    it("moves focus with ArrowDown and ArrowUp, wrapping and skipping separators", async () => {
        const target = mountDropdown();
        await open(target);
        const [first, second, third] = menuItems(target);

        press(first, "ArrowDown");
        expect(document.activeElement).toBe(second);
        press(second, "ArrowDown");
        expect(document.activeElement).toBe(third);
        press(third, "ArrowDown");
        expect(document.activeElement).toBe(first);
        press(first, "ArrowUp");
        expect(document.activeElement).toBe(third);
        press(third, "ArrowUp");
        expect(document.activeElement).toBe(second);
    });

    it("jumps to the first and last item with Home and End", async () => {
        const target = mountDropdown();
        await open(target);
        const [first, second, third] = menuItems(target);

        press(first, "End");
        expect(document.activeElement).toBe(third);
        press(third, "Home");
        expect(document.activeElement).toBe(first);
        press(second, "End");
        expect(document.activeElement).toBe(third);
    });

    it.each(["Enter", " "])("activates the focused item with %j and closes the menu", async (key) => {
        const onchange = vi.fn();
        const target = mountDropdown({ onchange });
        await open(target);
        const second = menuItems(target)[1];

        press(second, key);
        await tick();

        expect(onchange).toHaveBeenCalledExactlyOnceWith(items[2]);
        await tick();
        expect(target.querySelector("ul")).toBeNull();
    });

    it("still activates an item with a click", async () => {
        const onchange = vi.fn();
        const target = mountDropdown({ onchange });
        await open(target);

        menuItems(target)[2].click();
        flushSync();

        expect(onchange).toHaveBeenCalledExactlyOnceWith(items[3]);
        await tick();
        expect(target.querySelector("ul")).toBeNull();
    });

    it("closes on Escape and returns focus to the trigger", async () => {
        const target = mountDropdown();
        await open(target);
        const trigger = target.querySelector<HTMLButtonElement>(".dropdown-toggle button")!;
        expect(document.activeElement).not.toBe(trigger);
        // jsdom has no layout, and the focus return skips triggers without client rects.
        trigger.getClientRects = () => [{}] as unknown as DOMRectList;

        window.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true, cancelable: true }));
        flushSync();

        await tick();
        expect(target.querySelector("ul")).toBeNull();
        expect(document.activeElement).toBe(trigger);
    });

    it("hands isOpen to a custom trigger snippet", async () => {
        type SnippetArgs = { toggleMenu: (e: MouseEvent) => void; isOpen: boolean };
        let read!: () => SnippetArgs;
        const children = createRawSnippet<[SnippetArgs]>((args) => {
            read = args;
            return {
                render: () => `<button type="button" aria-label="More"></button>`,
                setup: (button) => {
                    button.addEventListener("click", (e) => args().toggleMenu(e as MouseEvent));
                },
            };
        });
        const target = mountDropdown({ children });
        const trigger = target.querySelector<HTMLButtonElement>('button[aria-label="More"]')!;
        expect(read().isOpen).toBe(false);

        trigger.click();
        await tick();
        await tick();

        expect(read().isOpen).toBe(true);
        expect(menuItems(target)).toHaveLength(3);
    });
});
