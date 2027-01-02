<script lang="ts">
    import { tick } from "svelte";
    import { _ } from "svelte-i18n";
    import { defaultLayout, trailColumns, type TableLayout } from "#lib/models/trail_table.ts";

    let { layout, onchange, canFit, fit, resetWidths }: {
        layout: TableLayout;
        onchange: (layout: TableLayout) => void;
        canFit: boolean;
        fit: () => void;
        resetWidths: () => void;
    } = $props();

    const id = $props.id();
    let trigger: HTMLButtonElement;
    let panel: HTMLDivElement;
    let list: HTMLOListElement;
    let drag = $state<{ pointer: number; from: number; to: number }>();

    function position() {
        if (!panel?.matches(":popover-open")) return;
        const anchor = trigger.getBoundingClientRect();
        const right = Math.min(anchor.right, document.documentElement.clientWidth - 8);
        panel.style.left = `${Math.max(8, right - panel.offsetWidth)}px`;
        panel.style.top = `${Math.max(8, Math.min(anchor.bottom + 4, innerHeight - panel.offsetHeight - 8))}px`;
    }

    async function move(from: number, to: number, button?: HTMLElement) {
        if (from === to || to < 1 || to >= layout.length) return;
        const next = layout.slice();
        next.splice(to, 0, ...next.splice(from, 1));
        onchange(next);
        await tick();
        button?.focus();
    }

    function start(event: PointerEvent & { currentTarget: HTMLElement }, from: number) {
        if (event.button !== 0 || !event.isPrimary) return;
        event.preventDefault();
        event.currentTarget.setPointerCapture(event.pointerId);
        drag = { pointer: event.pointerId, from, to: from };
    }

    function preview(event: PointerEvent) {
        if (event.pointerId !== drag?.pointer) return;
        const bounds = panel.getBoundingClientRect();
        if (event.clientY < bounds.top + 32) panel.scrollTop -= 12;
        if (event.clientY > bounds.bottom - 32) panel.scrollTop += 12;
        const index = Array.from(list.children).findIndex(row => row.getBoundingClientRect().bottom > event.clientY);
        drag.to = index < 0 ? layout.length - 1 : Math.max(1, index);
    }

    function drop(event: PointerEvent) {
        if (event.pointerId !== drag?.pointer) return;
        move(drag.from, drag.to);
        drag = undefined;
    }

    function action(run: () => void) {
        run();
        panel.hidePopover();
        trigger.focus();
    }
</script>

<svelte:window onresize={position} onscroll={position} />

<div class="flex justify-end mb-2">
    <button type="button" class="trigger border border-input-border" bind:this={trigger} popovertarget={id}>
        <i class="fa fa-table-columns" aria-hidden="true"></i>{$_("table-columns")}
        <i class="fa fa-chevron-down text-xs" aria-hidden="true"></i>
    </button>
</div>
<div bind:this={panel} {id} popover="auto" role="group" aria-label={$_("table-columns")}
    class="panel bg-menu-background border border-input-border shadow-lg"
    onbeforetoggle={event => {
        drag = undefined;
        if (event.newState === "open") requestAnimationFrame(position);
    }}>
    <div class="flex items-center justify-between pl-2 font-medium">
        {$_("table-columns")}
        <button type="button" popovertarget={id} popovertargetaction="hide" aria-label={$_("close")}>
            <i class="fa fa-xmark" aria-hidden="true"></i>
        </button>
    </div>
    <ol bind:this={list}>
        {#each layout as item, index (item.id)}
            {const label = $derived($_(trailColumns.find(column => column.id === item.id)!.label))}
            <li class={{
                dragging: drag?.from === index,
                before: drag?.to === index && drag.from > index,
                after: drag?.to === index && drag.from < index,
            }}>
                {#if index}
                    <!-- svelte-ignore a11y_no_static_element_interactions (Adjacent buttons provide single-click and keyboard alternatives.) -->
                    <span class="grip" aria-hidden="true" onpointerdown={event => start(event, index)}
                        onpointermove={preview} onpointerup={drop} onlostpointercapture={() => drag = undefined}>
                        <i class="fa fa-grip-vertical"></i>
                    </span>
                {:else}
                    <i class="fa fa-lock lock" aria-hidden="true"></i>
                {/if}
                <label>
                    <input type="checkbox" class="accent-primary" checked={item.visible} disabled={!index}
                        onchange={() => onchange(layout.map(entry => entry === item ? { ...entry, visible: !entry.visible } : entry))} />
                    {label}
                </label>
                {#if index}
                    {#each [-1, 1] as step}
                        {const title = $derived(`${label}: ${$_(step < 0 ? "table-move-up" : "table-move-down")}`)}
                        <button type="button" {title} aria-label={title}
                            aria-disabled={index + step < 1 || index + step >= layout.length}
                            onclick={event => move(index, index + step, event.currentTarget)}>
                            <i class="fa fa-arrow-{step < 0 ? 'up' : 'down'}" aria-hidden="true"></i>
                        </button>
                    {/each}
                {/if}
            </li>
        {/each}
    </ol>
    <div class="actions border-t border-input-border">
        <button type="button" disabled={!canFit} onclick={() => action(fit)}>
            <i class="fa fa-arrows-left-right" aria-hidden="true"></i>{$_("table-fit-all")}
        </button>
        <button type="button" onclick={() => action(resetWidths)}>
            <i class="fa fa-rotate-left" aria-hidden="true"></i>{$_("table-reset-widths")}
        </button>
        <button type="button" onclick={() => action(() => onchange(defaultLayout()))}>
            <i class="fa fa-table" aria-hidden="true"></i>{$_("table-reset-layout")}
        </button>
    </div>
</div>

<style>
    .panel {
        position: fixed;
        inset: auto;
        margin: 0;
        width: min(20rem, 100% - 1rem);
        max-height: calc(100dvh - 1rem);
        overflow: auto;
        overscroll-behavior: contain;
        color: inherit;
        padding: .5rem;
        border-radius: .75rem;
        font-size: .875rem;
    }
    button, label, li { display: flex; align-items: center; }
    button, label { cursor: pointer; gap: .6rem; min-height: 2.25rem; }
    button { justify-content: center; min-width: 2.25rem; border-radius: .5rem; }
    button:is(:disabled, [aria-disabled=true]) { opacity: .35; cursor: default; }
    button:enabled:not([aria-disabled=true]):hover, li:has(label:hover) { background: rgb(var(--secondary-hover)); }
    .trigger { font-size: .85rem; padding: 0 .75rem; }
    label { flex: 1; overflow-wrap: anywhere; }
    label:has(:disabled) { cursor: default; }
    .grip, .lock { width: 2rem; text-align: center; opacity: .6; }
    .grip { cursor: grab; padding-block: .55rem; touch-action: none; user-select: none; }
    .dragging { opacity: .5; }
    .before { box-shadow: inset 0 2px currentColor; }
    .after { box-shadow: inset 0 -2px currentColor; }
    .actions { margin-top: .4rem; padding-top: .4rem; }
    .actions button { width: 100%; padding: .4rem .55rem; justify-content: flex-start; text-align: left; }
</style>
