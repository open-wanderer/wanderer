<script module lang="ts">
    export type SearchItem = {
        text: string;
        description?: string;
        value: any;
        icon: string;
    };
</script>

<script lang="ts">
    import { onDestroy, type Snippet } from "svelte";
    import { _ } from "svelte-i18n";
    import { fade } from "svelte/transition";
    import SearchList from "./search_list.svelte";
    import TextField from "./text_field.svelte";

    interface Props {
        maxSearchLength?: number;
        timeBetweenUpdates?: number,
        value?: string;
        items?: SearchItem[];
        shortcut?: SearchItem;
        placeholder?: string;
        large?: boolean;
        extraClasses?: string;
        label?: string;
        ariaLabel?: string;
        clearAfterSelect?: boolean;
        dismissOnEscape?: boolean;
        prepend?: Snippet<[any]>;
        onupdate?: (q: string) => void;
        onclick?: (item: SearchItem) => void;
    }

    let {
        maxSearchLength = 5,
        timeBetweenUpdates = 500,
        value = $bindable(""),
        items = $bindable([]),
        shortcut,
        placeholder = "Search...",
        large = false,
        extraClasses = "",
        label = "",
        ariaLabel,
        clearAfterSelect = true,
        dismissOnEscape = false,
        prepend,
        onupdate,
        onclick,
    }: Props = $props();

    let lastSearch: string = "";
    let rightPadding = $derived(shortcut && value ? "pr-22" : large ? "pr-12" : "pr-10");
    let wrapper: HTMLDivElement;
    function dismissOutside(event: Event) {
        if (dismissOnEscape && dropDownOpen && event.target instanceof Node && !wrapper.contains(event.target)) searching = false;
    }
    function leaveInput(event: FocusEvent) {
        if (!dismissOnEscape || !(event.relatedTarget instanceof Element) || !wrapper.querySelector('ul')?.contains(event.relatedTarget)) searching = false;
    }

    let searching: boolean = $state(false);
    let typingTimer: ReturnType<typeof setTimeout> | undefined;
    onDestroy(() => clearTimeout(typingTimer));

    let dropDownOpen = $derived(
        value.length > 0 && items.length > 0 && searching,
    );

    function onSearchType() {
        if (dismissOnEscape) searching = true;
        clearTimeout(typingTimer);
        if (!value || Math.abs(value.length - lastSearch.length) > maxSearchLength) {
            update(value);
            return;
        }
        typingTimer = setTimeout(() => {
            update(value);
        }, timeBetweenUpdates);
    }

    function update(q: string) {
        lastSearch = q;
        onupdate?.(q);
    }

    function handleItemClick(e: Event, item: SearchItem) {
        e.stopPropagation();
        clearTimeout(typingTimer);
        searching = false;
        onclick?.(item);
        if (clearAfterSelect) {
            clear();
        }
    }

    function clear() {
        clearTimeout(typingTimer);
        searching = false;
        value = "";
        items = [];
        update(value);
    }

    function handleKeydown(event: KeyboardEvent) {
        if (dismissOnEscape && event.key === "ArrowDown" && event.target instanceof HTMLInputElement) {
            searching = true;
        }
        if (!dismissOnEscape || !dropDownOpen || event.key !== "Escape" || event.isComposing) return;
        event.preventDefault();
        event.stopPropagation();
        (event.currentTarget as HTMLElement).querySelector<HTMLInputElement>('input')?.focus();
        searching = false;
    }
</script>

<svelte:document onfocusin={dismissOutside} onpointerdown={dismissOutside} />

<div bind:this={wrapper} class="relative {extraClasses}" onkeydowncapture={handleKeydown} role="presentation"
    onfocusout={event => {
        if (!(event.relatedTarget instanceof Node) || !event.currentTarget.contains(event.relatedTarget)) searching = false;
    }} onclick={event => { if (dismissOnEscape && event.target instanceof HTMLInputElement) searching = true; }}>
    <span
        class="absolute {large
            ? 'bottom-[31px]'
            : 'bottom-[25px]'} translate-y-1/2 left-0 pl-4"
    >
        <i class="fa fa-search" class:text-xl={large}></i>
    </span>
    {#if value.length > 0}
        <button
            aria-label={$_("clear")}
            type="button"
            class="btn-icon absolute {large
                ? 'bottom-[31px]'
                : 'bottom-[25px]'} translate-y-1/2 {shortcut ? 'right-12' : 'right-2'}"
            onclick={clear}
            in:fade={{ duration: 150 }}
            out:fade={{ duration: 150 }}
        >
            <i class="fa fa-close text-sm"></i>
        </button>
    {/if}
    <TextField
        type="search"
        name="q"
        autocomplete="off"
        {label}
        {ariaLabel}
        extraClasses="{rightPadding} {large
            ? 'pl-12 py-4 text-xl min-w-80 w-[33vw] max-w-[532px] rounded-xl'
            : 'pl-10'}"
        {placeholder}
        bind:value
        oninput={onSearchType}
        onfocusin={() => (searching = true)}
        onfocusout={leaveInput}
    ></TextField>

    {#if dropDownOpen}
        <SearchList {items} extraClasses="w-full" {prepend} onclick={handleItemClick}></SearchList>
    {/if}
    <!-- Keep the first suggestion next in the tab order while the menu is open. -->
    {#if shortcut}
        <button
            type="button"
            class="btn-icon absolute right-2 translate-y-1/2 {large ? 'bottom-[31px]' : 'bottom-[25px]'}"
            aria-label={shortcut.text}
            title={shortcut.text}
            onclick={(event) => shortcut && handleItemClick(event, shortcut)}
        >
            <i class="fa fa-{shortcut.icon} text-sm" aria-hidden="true"></i>
        </button>
    {/if}
</div>
