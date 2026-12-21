<script module lang="ts">
    export type DropdownItem = {
        text: string;
        value: any;
        icon?: string;
        separator?: boolean;
        danger?: boolean;
    };
</script>

<script lang="ts">
    import { closeDropdownOnEscape } from "#lib/util/dropdown_escape.ts";
    import { placeDropdownMenu, type DropdownPlacement } from "#lib/util/dropdown_position.ts";
    import { flushSync, tick, type Snippet } from "svelte";
    import { fly } from "svelte/transition";

    interface Props {
        items?: DropdownItem[];
        size?: string;
        children?: Snippet<[any]>;
        onchange?: (item: DropdownItem) => void;
        onmenuopen?: () => void;
    }

    let { items = [], size = "regular", children, onchange, onmenuopen }: Props = $props();

    let isOpen = $state(false);
    let dropdownRoot: HTMLDivElement;
    // After a mouse open the focus stays where the pointer put it; the arrow keys
    // then move it into the menu from whatever inside the dropdown holds it.
    function handleWindowKeydown(event: KeyboardEvent) {
        if (!isOpen) return;
        if (event.key === "Escape") {
            closeDropdownOnEscape(event, dropdownRoot, () => isOpen = false);
            return;
        }
        if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
        if (event.isComposing || event.defaultPrevented) return;
        const active = document.activeElement;
        if (
            !menuElement ||
            !active ||
            !dropdownRoot.contains(active) ||
            menuElement.contains(active)
        ) {
            return;
        }
        event.preventDefault();
        focusItem(event.key === "ArrowDown" ? 0 : -1);
    }

    let menuElement: HTMLUListElement | undefined = $state();
    let dropdownToggleElement: HTMLDivElement;
    let originProbe: HTMLSpanElement | undefined = $state();
    let placement: DropdownPlacement | undefined = $state();

    export async function toggleMenu(e: MouseEvent | KeyboardEvent) {
        e.stopPropagation();
        e.preventDefault();

        // A click that was not made with a pointer has detail 0: Enter or Space on
        // the trigger, or assistive technology.
        const byKeyboard = e instanceof KeyboardEvent || e.detail === 0;

        isOpen = !isOpen;

        if (!isOpen) return;
        placement = undefined;
        onmenuopen?.();
        await tick();
        if (!isOpen || !menuElement) return;
        placeMenu(menuElement);
        if (!byKeyboard) return;
        // The menu is hidden until its placement is rendered, and hidden items can't take focus.
        flushSync();
        focusItem(0);
    }

    function menuItemElements() {
        return Array.from(
            menuElement?.querySelectorAll<HTMLElement>('[role="menuitem"]') ?? [],
        );
    }

    function focusItem(index: number) {
        const entries = menuItemElements();
        if (entries.length === 0) return;
        const entry = entries[(index + entries.length) % entries.length];
        entry.focus({ preventScroll: true });
        // A menu taller than the room beside its trigger scrolls inside itself, and the
        // focused item has to be seen; nothing moves when it already is.
        entry.scrollIntoView?.({ block: "nearest", inline: "nearest" });
    }

    function focusTrigger() {
        dropdownToggleElement
            .querySelector<HTMLElement>("button, a[href]")
            ?.focus({ preventScroll: true });
    }

    function handleItemKeydown(e: KeyboardEvent, item: DropdownItem) {
        if (e.isComposing) return;
        const entries = menuItemElements();
        const current = entries.indexOf(e.currentTarget as HTMLElement);
        switch (e.key) {
            case "ArrowDown":
                focusItem(current + 1);
                break;
            case "ArrowUp":
                focusItem(current - 1);
                break;
            case "Home":
                focusItem(0);
                break;
            case "End":
                focusItem(entries.length - 1);
                break;
            case "Enter":
            case " ":
                // The focused item is removed with the menu, so focus goes back first.
                closeMenu();
                focusTrigger();
                onchange?.(item);
                break;
            case "Tab":
                closeMenu();
                return;
            default:
                return;
        }
        e.preventDefault();
        e.stopPropagation();
    }

    function placeMenu(menu: HTMLUListElement): void {
        const toggle = dropdownToggleElement.getBoundingClientRect();
        // A max height from an earlier placement must not hide how tall the menu really is.
        const borders = menu.offsetHeight - menu.clientHeight;
        const origin = originProbe?.getBoundingClientRect();
        placement = placeDropdownMenu({
            toggle,
            menu: { width: menu.offsetWidth, height: menu.scrollHeight + borders },
            viewport: {
                width: document.documentElement.clientWidth,
                height: window.innerHeight,
            },
            origin: { x: origin?.left ?? 0, y: origin?.top ?? 0 },
        });
    }

    // The menu is fixed so overflow ancestors cannot clip it; it is measured when it opens,
    // again when its size changes (late items) and when the page scrolls or resizes.
    $effect(() => {
        const menu = menuElement;
        if (!isOpen || !menu) return;

        let active = true;
        const replace = () => {
            if (active) placeMenu(menu);
        };
        const handleScroll = (event: Event) => {
            if (event.target instanceof Node && menu.contains(event.target)) return;
            replace();
        };

        const observer = new ResizeObserver(replace);
        observer.observe(menu);
        window.addEventListener("resize", replace);
        document.addEventListener("scroll", handleScroll, true);

        return () => {
            active = false;
            observer.disconnect();
            window.removeEventListener("resize", replace);
            document.removeEventListener("scroll", handleScroll, true);
        };
    });

    function closeMenu() {
        isOpen = false;
    }

    function handleItemClick(
        e: MouseEvent,
        item: { text: string; value: any },
    ) {
        e.preventDefault();
        e.stopPropagation();
        // The clicked item is removed with the menu, so focus goes back first and an
        // action that opens a dialog finds the trigger focused.
        closeMenu();
        focusTrigger();
        onchange?.(item);
    }

    function handleWindowClick(e: MouseEvent) {
        if (
            (e.target as HTMLElement).parentElement?.classList.contains(
                "dropdown-toggle",
            )
        ) {
            return;
        }

        isOpen = false;
    }
</script>

<svelte:window onmouseup={handleWindowClick} onkeydown={handleWindowKeydown} />

<div class="dropdown relative" bind:this={dropdownRoot}>
    <div class="dropdown-toggle" bind:this={dropdownToggleElement}>
        {#if children}{@render children({ toggleMenu, isOpen })}{:else}
            <button
                aria-label="Toggle menu"
                class="btn-icon flex items-center justify-center"
                onclick={toggleMenu}
                type="button"
            >
                <i class="fa fa-ellipsis-vertical text-{size}"></i>
            </button>
        {/if}
    </div>

    {#if isOpen}
        <!-- Zero-size fixed probe: its position is the origin of the containing block for fixed descendants
             (0, 0 unless a transformed or filtered ancestor establishes one). -->
        <span
            aria-hidden="true"
            class="fixed top-0 left-0 w-0 h-0 pointer-events-none"
            style="transition: none"
            bind:this={originProbe}
        ></span>
        <ul
            class="menu fixed w-max max-w-[calc(100vw-1rem)] bg-menu-background border border-input-border shadow-md rounded-l-xl overflow-hidden"
            class:none={isOpen}
            class:rounded-b-xl={!placement?.upward}
            class:rounded-t-xl={placement?.upward}
            role="menu"
            style="z-index: 1001"
            style:visibility={placement ? "visible" : "hidden"}
            style:top="{placement?.top ?? 0}px"
            style:left="{placement?.left ?? 0}px"
            style:max-height={placement?.maxHeight != null ? `${placement.maxHeight}px` : undefined}
            style:overflow-y={placement?.maxHeight != null ? "auto" : undefined}
            in:fly={{ y: -10, duration: 150 }}
            out:fly={{ y: -10, duration: 150 }}
            bind:this={menuElement}
        >
            {#each items as item}
                {#if item.separator}
                    <li class="px-3 py-2" role="separator" aria-hidden="true">
                        <div class="border-t border-input-border"></div>
                    </li>
                {:else}
                    <li
                        class="menu-item flex items-center px-4 py-3 cursor-pointer hover:bg-menu-item-background-hover focus:bg-menu-item-background-focus transition-colors"
                        class:hover:text-red-500={item.danger}
                        class:focus:text-red-500={item.danger}
                        role="menuitem"
                        tabindex="-1"
                        onclick={(e) => handleItemClick(e, item as { text: string; value: any })}
                        onkeydown={(e) => handleItemKeydown(e, item)}
                    >
                        {#if item.icon}
                            <i class="fa fa-{item.icon} mr-3 shrink-0"></i>
                        {/if}
                        <span class="min-w-0 wrap-break-word">{item.text}</span>
                    </li>
                {/if}
            {/each}
        </ul>
    {/if}
</div>

<style>
</style>
