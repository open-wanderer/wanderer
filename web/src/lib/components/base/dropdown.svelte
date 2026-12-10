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

    export async function toggleMenu(e: MouseEvent | KeyboardEvent) {
        e.stopPropagation();
        e.preventDefault();

        // A click that was not made with a pointer has detail 0: Enter or Space on
        // the trigger, or assistive technology.
        const byKeyboard = e instanceof KeyboardEvent || e.detail === 0;

        isOpen = !isOpen;

        if (isOpen && dropdownElement) {
            await tick();

            const toggleRect = dropdownToggleElement.getBoundingClientRect();
            const dropdownRect = dropdownElement.getBoundingClientRect();
            dropdownElement.style.visibility = "";

            // Viewport dimensions
            const viewportHeight = window.innerHeight;
            const spaceBelowViewport = viewportHeight - toggleRect.bottom;
            const spaceAboveViewport = toggleRect.top;

            // Container dimensions
            const scrollContainer =
                dropdownElement.closest(".scroll-x-only") ?? document.body;
            const containerRect = scrollContainer.getBoundingClientRect();
            const spaceBelowContainer =
                containerRect.bottom - toggleRect.bottom;
            const spaceAboveContainer = toggleRect.top - containerRect.top;

            // Effective space
            const spaceBelow = Math.min(
                spaceBelowViewport,
                spaceBelowContainer,
            );
            const spaceAbove = Math.min(
                spaceAboveViewport,
                spaceAboveContainer,
            );

            // Determine direction
            const openUpward =
                spaceBelow < dropdownRect.height &&
                spaceAbove > dropdownRect.height;

            if (openUpward) {
                dropdownElement.classList.remove("rounded-b-xl");
                dropdownElement.classList.add("rounded-t-xl");
                dropdownElement.style.top = `${-8 - dropdownRect.height}px`;
            } else {
                dropdownElement.classList.remove("rounded-t-xl");
                dropdownElement.classList.add("rounded-b-xl");
                dropdownElement.style.top = `${toggleRect.height + 8}px`;
            }
        }

        if (isOpen && byKeyboard) {
            await tick();
            focusItem(0);
        }
    }

    function menuItemElements() {
        return Array.from(
            dropdownElement?.querySelectorAll<HTMLElement>('[role="menuitem"]') ?? [],
        );
    }

    function focusItem(index: number) {
        const entries = menuItemElements();
        if (entries.length === 0) return;
        entries[(index + entries.length) % entries.length].focus({ preventScroll: true });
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
        onchange?.(item);
        closeMenu();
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
            class="menu absolute bg-menu-background border border-input-border shadow-md rounded-l-xl rounded-b-xl right-0 overflow-hidden"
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
                            <i class="fa fa-{item.icon} mr-3"></i>
                        {/if}
                        <span class="whitespace-nowrap">{item.text}</span>
                    </li>
                {/if}
            {/each}
        </ul>
    {/if}
</div>

<style>
</style>
