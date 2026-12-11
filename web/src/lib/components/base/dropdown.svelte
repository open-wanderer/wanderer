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
    import { tick, type Snippet } from "svelte";
    import { fly } from "svelte/transition";

    interface Props {
        items?: DropdownItem[];
        size?: string;
        children?: Snippet<[any]>;
        onchange?: (item: DropdownItem) => void;
    }

    let { items = [], size = "regular", children, onchange }: Props = $props();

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
            !dropdownElement ||
            !active ||
            !dropdownRoot.contains(active) ||
            dropdownElement.contains(active)
        ) {
            return;
        }
        event.preventDefault();
        focusItem(event.key === "ArrowDown" ? 0 : -1);
    }

    let dropdownElement: HTMLUListElement | undefined = $state();
    let dropdownToggleElement: HTMLDivElement;

    const EDGE_MARGIN = 8;

    // The smallest height a menu is squeezed to when the window leaves it less room.
    const MIN_MENU_HEIGHT = 96;

    // Opens the menu where it can be read: upwards when the space below, bounded by the
    // window and the closest scroll container, is too small and the space above is not;
    // on the larger side, scrolling inside itself, when it fits on neither; and aligned to
    // the trigger's left edge when right-aligned it would leave the window or the container.
    function placeMenu(menu: HTMLUListElement) {
        menu.style.top = "";
        menu.style.left = "";
        menu.style.maxHeight = "";
        menu.style.overflowY = "";
        menu.classList.remove("left-0", "right-auto", "rounded-t-xl");
        menu.classList.add("right-0", "rounded-b-xl");

        const toggleRect = dropdownToggleElement.getBoundingClientRect();
        const menuRect = menu.getBoundingClientRect();
        const containerRect = menu.closest(".scroll-x-only")?.getBoundingClientRect();

        const spaceBelow =
            Math.min(window.innerHeight, containerRect?.bottom ?? Infinity) -
            toggleRect.bottom;
        const spaceAbove = toggleRect.top - Math.max(0, containerRect?.top ?? 0);

        const fitsBelow = spaceBelow >= menuRect.height;
        const above = !fitsBelow && spaceAbove > spaceBelow;
        const fitsSide = above ? spaceAbove > menuRect.height : fitsBelow;
        let height = menuRect.height;
        if (!fitsSide) {
            const room = above ? spaceAbove - 2 * EDGE_MARGIN : spaceBelow - EDGE_MARGIN;
            height = Math.min(menuRect.height, Math.max(room, MIN_MENU_HEIGHT));
            menu.style.maxHeight = `${height}px`;
            menu.style.overflowY = "auto";
        }
        if (above) {
            menu.classList.remove("rounded-b-xl");
            menu.classList.add("rounded-t-xl");
            menu.style.top = `${-EDGE_MARGIN - height}px`;
        }

        const leftBound = Math.max(EDGE_MARGIN, containerRect?.left ?? 0);
        const rightBound = Math.min(
            window.innerWidth - EDGE_MARGIN,
            containerRect?.right ?? Infinity,
        );
        if (menuRect.left < leftBound) {
            menu.classList.remove("right-0");
            menu.classList.add("left-0", "right-auto");
            const aligned = menu.getBoundingClientRect();
            const overflow = aligned.right - rightBound;
            if (overflow > 0) {
                menu.style.left = `${-Math.min(overflow, Math.max(aligned.left - leftBound, 0))}px`;
            }
        }
    }

    export async function toggleMenu(e: MouseEvent | KeyboardEvent) {
        e.stopPropagation();
        e.preventDefault();

        // A click that was not made with a pointer has detail 0: Enter or Space on
        // the trigger, or assistive technology.
        const byKeyboard = e instanceof KeyboardEvent || e.detail === 0;

        isOpen = !isOpen;

        if (!isOpen) return;
        await tick();
        if (!isOpen) return;
        if (dropdownElement) placeMenu(dropdownElement);
        if (byKeyboard) focusItem(0);
    }

    function menuItemElements() {
        return Array.from(
            dropdownElement?.querySelectorAll<HTMLElement>('[role="menuitem"]') ?? [],
        );
    }

    function focusItem(index: number) {
        const entries = menuItemElements();
        if (entries.length === 0) return;
        const entry = entries[(index + entries.length) % entries.length];
        entry.focus({ preventScroll: true });
        // A menu that fits neither above nor below the trigger reaches past the window,
        // and the focused item has to be seen; nothing moves when it already is.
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
        <ul
            class="menu absolute w-max max-w-[calc(100vw-1rem)] bg-menu-background border border-input-border shadow-md rounded-l-xl rounded-b-xl right-0 overflow-hidden"
            class:none={isOpen}
            role="menu"
            style="z-index: 1001"
            in:fly={{ y: -10, duration: 150 }}
            out:fly={{ y: -10, duration: 150 }}
            bind:this={dropdownElement}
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
