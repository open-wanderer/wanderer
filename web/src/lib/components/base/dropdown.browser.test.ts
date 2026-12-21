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

    it("scrolls the focused item into view only as far as needed, so a menu that reaches past the window stays usable", async () => {
        const scrollIntoView = vi.fn();
        Element.prototype.scrollIntoView = scrollIntoView;
        const target = mountDropdown();
        await open(target);
        const [, second, third] = menuItems(target);

        press(second, "ArrowDown");
        press(third, "End");

        expect(scrollIntoView).toHaveBeenCalledWith({ block: "nearest", inline: "nearest" });
        expect(scrollIntoView.mock.instances.at(-1)).toBe(third);
        delete (Element.prototype as { scrollIntoView?: unknown }).scrollIntoView;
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

type Box = { left: number; right: number; top: number; bottom: number; width: number; height: number };

function box(left: number, top: number, width: number, height: number): Box {
    return { left, top, width, height, right: left + width, bottom: top + height };
}

function rectOf(found: Box) {
    return { ...found, x: found.left, y: found.top, toJSON: () => found } as DOMRect;
}

type Layout = { toggle: Box; menu: { width: number; height: number }; windowWidth?: number };

// jsdom has no layout, so the window, the trigger and the menu get fixed sizes.
function stubLayout(layout: Layout) {
    vi.spyOn(Element.prototype, "getBoundingClientRect").mockImplementation(function (this: Element) {
        return rectOf(this.matches(".dropdown-toggle") ? layout.toggle : box(0, 0, 0, 0));
    });
    vi.spyOn(Element.prototype, "clientWidth", "get").mockImplementation(function (this: Element) {
        return this === document.documentElement ? (layout.windowWidth ?? 1024) : 0;
    });
    const isMenu = (element: Element) => element.matches('ul[role="menu"]');
    vi.spyOn(HTMLElement.prototype, "offsetWidth", "get").mockImplementation(function (this: HTMLElement) {
        return isMenu(this) ? layout.menu.width : 0;
    });
    vi.spyOn(HTMLElement.prototype, "offsetHeight", "get").mockImplementation(function (this: HTMLElement) {
        return isMenu(this) ? layout.menu.height : 0;
    });
    vi.spyOn(Element.prototype, "clientHeight", "get").mockImplementation(function (this: Element) {
        return isMenu(this) ? layout.menu.height : 0;
    });
    vi.spyOn(Element.prototype, "scrollHeight", "get").mockImplementation(function (this: Element) {
        return isMenu(this) ? layout.menu.height : 0;
    });
}

function insideScroller(target: HTMLElement) {
    const scroller = document.createElement("div");
    scroller.className = "overflow-x-auto overflow-y-clip";
    document.body.append(scroller);
    scroller.append(target);
}

function menuElement(target: HTMLElement) {
    return target.querySelector<HTMLElement>('ul[role="menu"]')!;
}

function wait(milliseconds: number) {
    return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

describe("Dropdown pointer selection", () => {
    it("focuses the trigger and drops the open state before onchange runs", async () => {
        let readOpen!: () => boolean;
        let focusedInChange: Element | null = null;
        let openInChange: boolean | undefined;
        const children = createRawSnippet<[{ toggleMenu: (e: MouseEvent) => void; isOpen: boolean }]>((args) => {
            readOpen = () => args().isOpen;
            return {
                render: () => `<button type="button" aria-label="More"></button>`,
                setup: (button) => {
                    button.addEventListener("click", (e) => args().toggleMenu(e as MouseEvent));
                },
            };
        });
        const onchange = vi.fn(() => {
            focusedInChange = document.activeElement;
            openInChange = readOpen();
        });
        const target = mountDropdown({ children, onchange });
        const trigger = target.querySelector<HTMLButtonElement>('button[aria-label="More"]')!;
        trigger.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }));
        await tick();
        await tick();
        expect(readOpen()).toBe(true);
        expect(document.activeElement).not.toBe(trigger);

        menuItems(target)[0].dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }));

        expect(onchange).toHaveBeenCalledExactlyOnceWith(items[0]);
        expect(focusedInChange).toBe(trigger);
        expect(openInChange).toBe(false);
    });

    it("focuses the default trigger button as well", async () => {
        const target = mountDropdown();
        const trigger = await mouseOpen(target);
        trigger.blur();

        menuItems(target)[1].dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, detail: 1 }));

        expect(document.activeElement).toBe(trigger);
    });
});

describe("Dropdown vertical placement", () => {
    const menu = { width: 160, height: 100 };

    it("opens upwards on the first opening when there is no room below", async () => {
        stubLayout({ toggle: box(900, 700, 40, 40), menu });
        const target = mountDropdown();
        await open(target);

        expect(menuElement(target).style.top).toBe("592px");
        expect(menuElement(target).classList.contains("rounded-t-xl")).toBe(true);
        expect(menuElement(target).classList.contains("rounded-b-xl")).toBe(false);
    });

    it("opens below the trigger when there is room, on the first and on later openings", async () => {
        stubLayout({ toggle: box(900, 100, 40, 40), menu });
        const target = mountDropdown();
        await open(target);
        expect(menuElement(target).style.top).toBe("148px");
        expect(menuElement(target).classList.contains("rounded-b-xl")).toBe(true);

        await open(target);
        await wait(50);
        await open(target);

        expect(menuElement(target).style.top).toBe("148px");
    });

    it("measures again on every opening", async () => {
        const layout = { toggle: box(900, 100, 40, 40), menu };
        stubLayout(layout);
        const target = mountDropdown();
        await open(target);
        expect(menuElement(target).style.top).toBe("148px");

        await open(target);
        await wait(50);
        layout.toggle = box(900, 700, 40, 40);
        await open(target);

        expect(menuElement(target).style.top).toBe("592px");
    });

    it("stays below and scrolls inside when there is no room above either", async () => {
        stubLayout({ toggle: box(900, 50, 40, 40), menu: { width: 160, height: 700 } });
        const target = mountDropdown();
        await open(target);

        expect(menuElement(target).style.top).toBe("98px");
        expect(menuElement(target).style.maxHeight).toBe("662px");
        expect(menuElement(target).style.overflowY).toBe("auto");
    });

    it("opens on the larger side and scrolls inside when the menu fits on neither", async () => {
        stubLayout({ toggle: box(900, 380, 40, 40), menu: { width: 160, height: 700 } });
        const target = mountDropdown();
        await open(target);

        expect(menuElement(target).style.maxHeight).toBe("364px");
        expect(menuElement(target).style.overflowY).toBe("auto");
        expect(menuElement(target).style.top).toBe("8px");
        expect(menuElement(target).classList.contains("rounded-t-xl")).toBe(true);
    });

    it("leaves the height alone when the menu fits", async () => {
        stubLayout({ toggle: box(900, 100, 40, 40), menu });
        const target = mountDropdown();
        await open(target);

        expect(menuElement(target).style.maxHeight).toBe("");
        expect(menuElement(target).style.overflowY).toBe("");
    });

    it("opens below inside a scroll container that ends there, because the container does not clip it", async () => {
        stubLayout({ toggle: box(900, 300, 40, 40), menu });
        const target = mountDropdown();
        insideScroller(target);
        await open(target);

        expect(menuElement(target).classList.contains("fixed")).toBe(true);
        expect(menuElement(target).style.top).toBe("348px");
    });

    it("follows the trigger when the page scrolls or the window changes while it is open", async () => {
        const layout = { toggle: box(900, 100, 40, 40), menu };
        stubLayout(layout);
        const target = mountDropdown();
        await open(target);

        layout.toggle = box(900, 60, 40, 40);
        document.dispatchEvent(new Event("scroll"));
        flushSync();
        expect(menuElement(target).style.top).toBe("108px");

        layout.toggle = box(900, 700, 40, 40);
        window.dispatchEvent(new Event("resize"));
        flushSync();
        expect(menuElement(target).style.top).toBe("592px");
    });

    it("is placed again when items that arrive late make it taller", async () => {
        const observers: (() => void)[] = [];
        vi.stubGlobal(
            "ResizeObserver",
            class {
                constructor(callback: () => void) {
                    observers.push(callback);
                }
                observe() {}
                unobserve() {}
                disconnect() {}
            },
        );
        try {
            const layout = { toggle: box(900, 600, 40, 40), menu: { width: 160, height: 100 } };
            stubLayout(layout);
            const target = mountDropdown();
            await open(target);
            expect(menuElement(target).style.top).toBe("648px");

            layout.menu = { width: 160, height: 140 };
            observers.forEach((report) => report());
            flushSync();

            expect(menuElement(target).style.top).toBe("452px");
        } finally {
            vi.unstubAllGlobals();
        }
    });

    it("focuses the first item only once the menu is visible", async () => {
        stubLayout({ toggle: box(900, 100, 40, 40), menu });
        const target = mountDropdown();
        const visibility: string[] = [];
        const focus = HTMLElement.prototype.focus;
        vi.spyOn(HTMLElement.prototype, "focus").mockImplementation(function (this: HTMLElement, options) {
            if (this.matches('[role="menuitem"]')) visibility.push(menuElement(target).style.visibility);
            focus.call(this, options);
        });
        await open(target);

        expect(visibility).toEqual(["visible"]);
    });
});

describe("Dropdown horizontal placement", () => {
    it("stays right-aligned when the left edge is inside the window", async () => {
        stubLayout({ toggle: box(900, 100, 40, 40), menu: { width: 160, height: 100 } });
        const target = mountDropdown();
        await open(target);

        expect(menuElement(target).style.left).toBe("780px");
    });

    it("starts 8px from the edge when right-aligned it would leave the window on the left", async () => {
        stubLayout({ toggle: box(10, 100, 40, 40), menu: { width: 160, height: 100 } });
        const target = mountDropdown();
        await open(target);

        expect(menuElement(target).style.left).toBe("8px");
    });

    it("stays right-aligned when it reaches past the left edge of a scroll container", async () => {
        stubLayout({ toggle: box(250, 100, 40, 40), menu: { width: 245, height: 100 } });
        const target = mountDropdown();
        insideScroller(target);
        await open(target);

        expect(menuElement(target).style.left).toBe("45px");
    });

    it("measures again after a resize on the next opening", async () => {
        const layout = { toggle: box(10, 100, 40, 40), menu: { width: 160, height: 100 } };
        stubLayout(layout);
        const target = mountDropdown();
        await open(target);
        expect(menuElement(target).style.left).toBe("8px");

        await open(target);
        await wait(50);
        layout.toggle = box(420, 100, 40, 40);
        await open(target);

        expect(menuElement(target).style.left).toBe("300px");
    });

    it("keeps a menu inside a window that is hardly wider than the menu", async () => {
        stubLayout({ toggle: box(150, 100, 40, 40), menu: { width: 300, height: 100 }, windowWidth: 320 });
        const target = mountDropdown();
        await open(target);

        expect(menuElement(target).style.left).toBe("8px");
    });

    it("lets the labels wrap and keeps the menu inside the window width", async () => {
        const target = mountDropdown();
        await open(target);

        const classes = menuElement(target).classList;
        expect(classes.contains("w-max")).toBe(true);
        expect(classes.contains("max-w-[calc(100vw-1rem)]")).toBe(true);
        expect(menuElement(target).querySelector(".whitespace-nowrap")).toBeNull();
    });
});
