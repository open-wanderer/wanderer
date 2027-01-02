<script lang="ts">
    import { _ } from "svelte-i18n";
    import { tick } from "svelte";
    import type { TrailColumn } from "#lib/models/trail_table.ts";

    let { column, width, limit, resize, fit }: {
        column: TrailColumn;
        width: number;
        limit: number;
        resize: (width?: number, commit?: boolean) => void;
        fit: () => void;
    } = $props();

    let drag = $state<{ pointer: number; x: number; start: number; moved: boolean }>();
    let tapped = false;
    let minimum = $derived(Math.min(column.min, limit));
    let label = $derived(`${$_(column.label)}: ${$_("width")}`);

    function start(event: PointerEvent & { currentTarget: HTMLElement }) {
        if (event.button !== 0 || !event.isPrimary || drag) return;
        tapped = false;
        event.preventDefault();
        event.currentTarget.focus({ preventScroll: true });
        event.currentTarget.setPointerCapture(event.pointerId);
        drag = { pointer: event.pointerId, x: event.clientX, start: width, moved: false };
    }

    function move(event: PointerEvent) {
        if (drag?.pointer !== event.pointerId) return;
        const delta = event.clientX - drag.x;
        if (!drag.moved && Math.abs(delta) < 3) return;
        drag.moved = true;
        resize(Math.min(limit, Math.max(minimum, Math.round(drag.start + delta))));
    }

    function finish(event: PointerEvent) {
        if (drag?.pointer !== event.pointerId) return;
        const { moved, start: dragStart } = drag;
        drag = undefined;
        if (moved && width === dragStart) resize();
        else if (moved) resize(width, true);
        // Moving the divider on pointerup can retarget the synthesized touch
        // click to the neighbouring sort button. Wait for that click first.
        else tapped = event.pointerType === "touch";
    }

    function cancel() {
        if (drag) resize();
        drag = undefined;
    }

    async function keydown(event: KeyboardEvent & { currentTarget: HTMLElement }) {
        if (event.key === "Escape") { cancel(); return; }
        if (drag) return;
        const step = event.shiftKey ? 1 : 10;
        if (event.key === "ArrowLeft" || event.key === "ArrowRight") {
            const delta = event.key === "ArrowLeft" ? -step : step;
            const next = Math.max(minimum, Math.min(limit, width + delta));
            if (next !== width) resize(next, true);
        } else if (event.key === "Enter") fit();
        else return;
        event.preventDefault();
        event.stopPropagation();
        const handle = event.currentTarget;
        await tick();
        handle.scrollIntoView({ block: "nearest", inline: "nearest" });
    }
</script>

<!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions (A focusable separator implements the WAI-ARIA splitter pattern.) -->
<div class={["resize", { dragging: !!drag }]} role="separator" tabindex="0"
    aria-label={label} aria-orientation="vertical" aria-valuenow={width}
    aria-valuemin={minimum} aria-valuemax={limit} aria-keyshortcuts="ArrowLeft ArrowRight Enter"
    title={`${label} · ${$_("table-fit-column")}`}
    onpointerdown={start} onpointermove={move} onpointerup={finish}
    onlostpointercapture={cancel} onpointercancel={cancel}
    onclick={() => { if (tapped) fit(); }} ondblclick={fit} onkeydown={keydown}>
</div>

<style>
    .resize {
        position: absolute;
        inset: 0 0 0 auto;
        width: 14px;
        cursor: col-resize;
        touch-action: none;
        user-select: none;
    }
    .resize::after {
        content: "";
        position: absolute;
        inset: 25% 1px 25% auto;
        width: 1px;
        opacity: 0;
        background: rgb(var(--content), .3);
    }
    :global(thead:hover th:not(:last-child)) .resize::after { opacity: 1; }
    @media (hover: none) {
        :global(th:not(:last-child)) .resize::after { opacity: 1; }
    }
    .resize:hover::after {
        opacity: 1;
        background: rgb(var(--content), .55);
    }
    .resize:is(:focus-visible, .dragging)::after {
        opacity: 1;
        inset-block: 0;
        width: 2px;
        background: rgb(var(--content));
    }
    .resize.dragging::after { height: 100vh; pointer-events: none; }
    @media (pointer: coarse) { .resize { width: 24px; } }
</style>
