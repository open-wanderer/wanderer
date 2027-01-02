<script lang="ts">
    import { onDestroy, tick } from "svelte";
    import { _ } from "svelte-i18n";
    import { trailColumns, type TableLayout } from "#lib/models/trail_table.ts";

    let { layout, onchange, canFit, fit }: {
        layout: TableLayout;
        onchange: (layout: TableLayout) => void;
        canFit: boolean;
        fit: () => void;
    } = $props();

    let list: HTMLOListElement;
    let drag = $state<{ pointer: number; from: number; to: number; y: number; panel: HTMLElement }>();
    let frame: number | undefined;
    let expanded = $state<string>();
    let announcement = $state("");
    let dragged = false;

    function cancel() {
        if (frame !== undefined) cancelAnimationFrame(frame);
        frame = undefined;
        drag = undefined;
    }

    onDestroy(cancel);

    function handleKey(event: KeyboardEvent & { currentTarget: HTMLButtonElement }, index: number) {
        if (event.key !== "ArrowUp" && event.key !== "ArrowDown") return;
        event.preventDefault();
        move(index, index + (event.key === "ArrowUp" ? -1 : 1), event.currentTarget);
    }

    async function move(from: number, to: number, button?: HTMLElement) {
        if (from === to || to < 1 || to >= layout.length) return;
        const next = layout.slice();
        next.splice(to, 0, ...next.splice(from, 1));
        const column = trailColumns.find(column => column.id === next[to].id)!;
        announcement = `${$_(column.label)}: ${to + 1} / ${next.length}`;
        onchange(next);
        await tick();
        button?.focus();
        button?.scrollIntoView({ block: "nearest", inline: "nearest" });
    }

    function start(event: PointerEvent & { currentTarget: HTMLElement }, from: number) {
        if (event.button !== 0 || !event.isPrimary || drag) return;
        dragged = false;
        event.preventDefault();
        event.currentTarget.setPointerCapture(event.pointerId);
        const panel = list.scrollHeight > list.clientHeight ? list : list.closest<HTMLElement>(".result-menu")!;
        drag = { pointer: event.pointerId, from, to: from, y: event.clientY, panel };
    }

    function preview(event: PointerEvent) {
        if (event.pointerId !== drag?.pointer) return;
        drag.y = event.clientY;
        updateTarget();
        if (frame === undefined) frame = requestAnimationFrame(scrollAtEdge);
    }

    function updateTarget() {
        if (!drag) return;
        const { y } = drag;
        const index = Array.from(list.children).findIndex(row => row.getBoundingClientRect().bottom > y);
        drag.to = index < 0 ? layout.length - 1 : Math.max(1, index);
    }

    // A stationary finger produces no pointermove events while the rows scroll past.
    function scrollAtEdge() {
        frame = undefined;
        if (!drag) return;
        const { panel, y } = drag;
        const bounds = panel.getBoundingClientRect();
        const direction = y < bounds.top + 32 ? -1 : y > bounds.bottom - 32 ? 1 : 0;
        if (!direction) return;
        const previous = panel.scrollTop;
        panel.scrollTop += direction * 6;
        if (panel.scrollTop === previous) return;
        updateTarget();
        frame = requestAnimationFrame(scrollAtEdge);
    }

    function drop(event: PointerEvent) {
        if (event.pointerId !== drag?.pointer) return;
        dragged = drag.from !== drag.to;
        if (dragged) expanded = undefined;
        move(drag.from, drag.to);
        cancel();
    }
</script>

<div class="panel">
    <div class="flex items-center justify-between px-[.45rem]">
        <span class="text-sm font-medium">{$_("table-columns")}</span>
        <button type="button" class="btn-icon" title={$_("table-fit-all")} aria-label={$_("table-fit-all")}
            disabled={!canFit} onclick={() => fit()}>
            <i class="fa fa-arrows-left-right" aria-hidden="true"></i>
        </button>
    </div>
    <span class="sr-only" role="status" aria-atomic="true">{announcement}</span>
    <ol bind:this={list}>
        {#each layout as item, index (item.id)}
            {const label = $derived($_(trailColumns.find(column => column.id === item.id)!.label))}
            <li class={{
                dragging: drag?.from === index,
                before: drag?.to === index && drag.from > index,
                after: drag?.to === index && drag.from < index,
            }}>
                {#if index}
                    {const title = $derived(`${label}: ↑ ${$_("table-move-up")}, ↓ ${$_("table-move-down")}`)}
                    <button type="button" class="grip" {title} aria-label={title} aria-keyshortcuts="ArrowUp ArrowDown"
                        aria-expanded={expanded === item.id}
                        onclick={event => {
                            if (!event.detail || !dragged) expanded = expanded === item.id ? undefined : item.id;
                        }}
                        onkeydown={event => handleKey(event, index)} onpointerdown={event => start(event, index)}
                        onpointermove={preview} onpointerup={drop} onpointercancel={cancel} onlostpointercapture={cancel}>
                        <i class="fa fa-grip-vertical" aria-hidden="true"></i>
                    </button>
                {:else}
                    <i class="fa fa-lock lock" aria-hidden="true"></i>
                {/if}
                <label>
                    <input type="checkbox" class="accent-primary" checked={item.visible} disabled={!index}
                        onchange={() => onchange(layout.map(entry => entry === item ? { ...entry, visible: !entry.visible } : entry))} />
                    {label}
                </label>
                {#if index && expanded === item.id}
                    {#each [-1, 1] as step}
                        {const action = $derived($_(step < 0 ? "table-move-up" : "table-move-down"))}
                        <button type="button" class="btn-icon" aria-label={`${label}: ${action}`} title={action}
                            disabled={index + step < 1 || index + step >= layout.length}
                            onclick={event => move(index, index + step, event.currentTarget.closest("li")!.querySelector(".grip")!)}>
                            <i class={step < 0 ? "fa fa-arrow-up" : "fa fa-arrow-down"} aria-hidden="true"></i>
                        </button>
                    {/each}
                {/if}
            </li>
        {/each}
    </ol>
</div>

<style>
    .panel { font-size: .8rem; }
    :global(.scroll-columns) .panel { display: flex; flex-direction: column; min-height: 0; }
    :global(.scroll-columns) ol {
        max-height: calc(11 * 2.25rem);
        min-height: 6.75rem;
        overflow-y: auto;
        overscroll-behavior: contain;
        /* Covers move with the list, hiding each shadow at its scroll limit. */
        --surface: rgb(var(--menu-background));
        --edge: rgba(var(--content), .12);
        background:
            linear-gradient(var(--surface) 50%, transparent) top / 100% 1rem local no-repeat,
            linear-gradient(transparent, var(--surface) 50%) bottom / 100% 1rem local no-repeat,
            linear-gradient(var(--edge), transparent) top / 100% .5rem no-repeat,
            linear-gradient(transparent, var(--edge)) bottom / 100% .5rem no-repeat;
    }
    .btn-icon { font-size: inherit; }
    .btn-icon:enabled { cursor: pointer; }
    .grip, label, li { display: flex; align-items: center; }
    .grip, label { cursor: pointer; gap: .6rem; min-height: 2.25rem; }
    button:disabled { opacity: .35; cursor: default; }
    .grip:hover, li:has(label:hover) { background: rgb(var(--secondary-hover)); }
    label { flex: 1; overflow-wrap: anywhere; }
    label:has(:disabled) { cursor: default; }
    .grip, .lock { width: 2rem; text-align: center; opacity: .6; }
    .grip { justify-content: center; border-radius: .45rem; cursor: grab; padding-block: .55rem; touch-action: none; user-select: none; }
    .grip:focus-visible { outline: 2px solid rgba(var(--input-border-focus)); outline-offset: -2px; }
    .dragging { opacity: .5; }
    .before { box-shadow: inset 0 2px currentColor; }
    .after { box-shadow: inset 0 -2px currentColor; }
</style>
