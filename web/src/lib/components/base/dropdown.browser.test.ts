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
