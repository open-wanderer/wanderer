<script lang="ts">
    import { _ } from "svelte-i18n";
    import { tick } from "svelte";
    import type { ColumnWidths, TrailColumn } from "#lib/models/trail_table.ts";

    let { column, widths, width, limit, fill = 0, resize, fit }: {
        widths: ColumnWidths;
        column: TrailColumn;
        width: number;
        limit: number;
        fill?: number;
        resize: (width?: number, commit?: boolean) => void;
        fit: () => void;
    } = $props();

    let drag = $state<{
        pointer: number; x: number; start: number; moved: boolean;
        viewport: HTMLElement; scroll: number; rightGap: number;
    }>();
    let clickType = "";
    let firstClick = false;
    let origin: ColumnWidths;
    $effect(() => {
        if (drag && widths !== origin) {
            drag = undefined;
            firstClick = false;
        }
    });
    let minimum = $derived(Math.min(Math.max(column.min, fill), limit));
    let label = $derived(`${$_(column.label)}: ${$_("width")}`);

    function start(event: PointerEvent & { currentTarget: HTMLElement }) {
        if (event.button !== 0 || !event.isPrimary || drag) return;
        clickType = "";
        origin = widths;
        event.preventDefault();
        event.currentTarget.focus({ preventScroll: true });
        event.currentTarget.setPointerCapture(event.pointerId);
        const viewport = event.currentTarget.closest<HTMLElement>(".viewport")!;
        drag = {
            pointer: event.pointerId, x: event.clientX, start: width, moved: false,
            viewport, scroll: viewport.scrollLeft,
            rightGap: viewport.getBoundingClientRect().right - event.currentTarget.getBoundingClientRect().right,
        };
    }

    async function move(event: PointerEvent) {
        if (drag?.pointer !== event.pointerId) return;
        const delta = event.clientX - drag.x;
        if (!drag.moved && Math.abs(delta) < 3) return;
        drag.moved = true;
        firstClick = false;
        const next = Math.min(limit, Math.max(minimum, Math.round(drag.start + delta)));
        const current = drag;
        resize(next);
        await tick();
        if (drag !== current) return;
        // Anchor to the initial position so reversing a drag also reverses
        // any automatic scrolling (including the browser's own clamping).
        current.viewport.scrollLeft = current.scroll + Math.max(0, next - current.start - current.rightGap);
    }

    function finish(event: PointerEvent & { currentTarget: HTMLElement }) {
        if (drag?.pointer !== event.pointerId) return;
        if (drag.moved && width === drag.start) { cancel(); return; }
        if (drag.moved) {
            resize(width, true);
            if (width < drag.start) void reveal(event.currentTarget);
        } else clickType = event.pointerType;
        drag = undefined;
    }

    async function reveal(handle: HTMLElement) {
        await tick();
        handle.scrollIntoView({ block: "nearest", inline: "nearest" });
    }

    function click(event: MouseEvent & { currentTarget: HTMLElement }) {
        // Browsers can synthesize dblclick after two short touch drags.
        // Only accept two completed mouse clicks or a single stationary tap.
        if (clickType === "touch" || (clickType === "mouse" && firstClick && event.detail === 2)) {
            fit();
            void reveal(event.currentTarget);
        }
        firstClick = clickType === "mouse" && event.detail === 1;
    }

    async function cancel() {
        if (!drag) return;
        const { viewport, scroll } = drag;
        drag = undefined;
        firstClick = false;
        resize();
        await tick();
        viewport.scrollLeft = scroll;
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
        await reveal(event.currentTarget);
    }
</script>

<!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions (A focusable separator implements the WAI-ARIA splitter pattern.) -->
<div class={["resize", { dragging: !!drag }]} role="separator" tabindex="0"
    aria-label={label} aria-orientation="vertical" aria-valuenow={width}
    aria-valuemin={minimum} aria-valuemax={limit} aria-keyshortcuts="ArrowLeft ArrowRight Enter"
    title={`${label} · ${$_("table-fit-column")}`}
    onpointerdown={start} onpointermove={move} onpointerup={finish}
    onlostpointercapture={cancel} onpointercancel={cancel}
    onclick={click} onkeydown={keydown}>
</div>

<style>
    :global(th:nth-child(n+3)) .resize { scroll-margin-left: var(--pinned-width); }
    .resize {
        position: absolute;
        inset: 0 0 0 auto;
        width: var(--grip-width);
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
    /* The divider itself indicates focus. Keep the native outline in forced colors. */
    @media (forced-colors: none) {
        .resize:focus { outline: none; }
    }
    .resize:is(:focus-visible, .dragging)::after {
        opacity: 1;
        inset-block: 0;
        width: 2px;
        background: rgb(var(--content));
    }
    .resize.dragging::after { height: 100vh; pointer-events: none; }
</style>
