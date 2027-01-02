<script lang="ts">
    import { onMount, tick, type Snippet } from "svelte";
    import { _ } from "svelte-i18n";

    let { children, pinnedWidth, available = $bindable(0) }: {
        children: Snippet;
        pinnedWidth: number;
        available?: number;
    } = $props();
    let viewport: HTMLDivElement;
    let bar: HTMLDivElement;
    let slider: HTMLInputElement | undefined = $state();
    let contentWidth = $state(0);
    // Keep native horizontal scrolling available until the first measurement.
    let overflow = $state(-1);
    let position = $state(0);
    let barHeight = $state(0);
    let fallback = $state(false);

    function sync(source: HTMLElement, target: HTMLElement) {
        // A resize can change the table's scroll range one frame before the
        // proxy catches up. Don't feed its old right edge back to the table.
        if (source === bar && bar.scrollWidth !== viewport.scrollWidth) return;
        position = source.scrollLeft;
        if (target.scrollLeft !== position) target.scrollLeft = position;
    }

    onMount(() => {
        const table = viewport.querySelector("table")!;
        const header = table.tHead!;

        // Older engines treat overflow: auto clip as auto hidden, trapping sticky
        // on both axes. Only those engines need help when the table overflows.
        const singleAxis = CSS.supports("named-feature(single-axis-scroll-container)");
        function pinHeader() {
            const bounds = table.getBoundingClientRect();
            const offset = Math.max(0, Math.min(-bounds.top, bounds.height - header.offsetHeight));
            // WebKit paints sticky body cells over a transformed thead.
            // Move the header cells themselves so the pinned pair stays on top.
            header.style.setProperty("--header-offset", `${offset}px`);
        }

        // Native focus scrolling does not account for the pinned header or
        // the sticky scrollbar. Measure after the browser has scrolled to focus.
        let focusFrame: number;
        function revealFocus(event: FocusEvent) {
            const target = event.target;
            if (!(target instanceof HTMLElement) || target === viewport) return;
            cancelAnimationFrame(focusFrame);
            focusFrame = requestAnimationFrame(() => {
                if (document.activeElement !== target || target.closest("[popover]")) return;
                if (fallback) pinHeader();
                const bounds = target.getBoundingClientRect();
                // Header and detail controls can be inside the scrollport but
                // hidden behind pinned cells after backwards tabbing.
                if (target.matches(":focus-visible") && target.closest("th:nth-child(n+3), td:nth-child(n+3)")) {
                    const frame = viewport.getBoundingClientRect();
                    const left = frame.left + pinnedWidth;
                    if (bounds.left < left || bounds.width > frame.right - left) viewport.scrollLeft += bounds.left - left;
                    else if (bounds.right > frame.right) viewport.scrollLeft += bounds.right - frame.right;
                }
                if (header.contains(target)) return;
                const top = header.rows[0].cells[0].getBoundingClientRect().bottom + 4;
                const bottom = (slider ?? bar).getBoundingClientRect().top - 4;
                if (bounds.top < top) window.scrollBy(0, bounds.top - top);
                else if (bounds.bottom > bottom) window.scrollBy(0, bounds.bottom - bottom);
            });
        }

        async function measure() {
            contentWidth = viewport.scrollWidth;
            overflow = contentWidth - viewport.clientWidth;
            const needsFallback = !singleAxis && overflow > 0;
            if (needsFallback !== fallback) {
                fallback = needsFallback;
                if (fallback) window.addEventListener("scroll", pinHeader, { passive: true });
                else {
                    window.removeEventListener("scroll", pinHeader);
                    header.style.removeProperty("--header-offset");
                }
            }
            if (fallback) pinHeader();
            // A scroll can precede the proxy's first layout or a change of width.
            await tick();
            if (!table.isConnected) return;
            sync(viewport, bar);
        }

        let frame: number;
        const observer = new ResizeObserver(() => {
            cancelAnimationFrame(frame);
            frame = requestAnimationFrame(measure);
        });
        observer.observe(viewport);
        observer.observe(table);
        // Changes above the table (e.g. expanded filters) can shift its top.
        observer.observe(document.body);
        viewport.addEventListener("focusin", revealFocus);
        const container = viewport;
        return () => {
            observer.disconnect();
            cancelAnimationFrame(frame);
            cancelAnimationFrame(focusFrame);
            container.removeEventListener("focusin", revealFocus);
            window.removeEventListener("scroll", pinHeader);
        };
    });
</script>

<div class={["frame rounded-xl", { left: position > 0, right: position < overflow - 1 }]}>
    <!-- Overlay scrollbars reserve no height. Keep the alternative before the rows in tab order. -->
    {#if overflow > 0 && barHeight <= 1}
        <input bind:this={slider} class="slider accent-primary" type="range" aria-label={$_("table-scroll-horizontal")}
            min="0" max={overflow} value={position}
            oninput={event => viewport.scrollLeft = event.currentTarget.valueAsNumber} />
    {/if}
    <!-- svelte-ignore a11y_no_noninteractive_tabindex (keyboard scrolling) -->
    <div class={["viewport", { fits: overflow === 0, fallback }]} role="region" aria-label={$_("table")} tabindex="0"
        style:--pinned-width="{pinnedWidth}px"
        bind:this={viewport} bind:clientWidth={available} onscroll={() => sync(viewport, bar)}>
        {@render children()}
    </div>
    <div class="bar" aria-hidden="true" tabindex="-1" bind:this={bar}
        bind:offsetHeight={barHeight} onscroll={() => sync(bar, viewport)}>
        <div style:width="{contentWidth}px"></div>
    </div>
</div>

<style>
    .frame {
        display: flex;
        flex-direction: column;
        position: relative;
        isolation: isolate;
        container-type: inline-size;
        width: 100%;
        min-width: 0;
        overflow: clip;
        /* Keep the outline inside the clip so the sticky corners can cover it. */
        padding: 1px;
        box-shadow: inset 0 0 0 1px rgb(var(--input-border));
    }
    .frame::before {
        content: "";
        position: sticky;
        top: 0;
        height: var(--radius-xl);
        margin-inline: -1px;
        margin-bottom: calc(-1 * var(--radius-xl));
        z-index: 4;
        pointer-events: none;
        --corner: transparent calc(var(--radius-xl) - 1px), rgb(var(--background)) var(--radius-xl);
        background:
            radial-gradient(circle at bottom right, var(--corner)) left / var(--radius-xl) 100% no-repeat,
            radial-gradient(circle at bottom left, var(--corner)) right / var(--radius-xl) 100% no-repeat;
    }
    .bar { overflow-x: auto; overflow-y: hidden; }
    .viewport { overflow: auto clip; scrollbar-width: none; }
    .viewport.fits { overflow: clip; }
    .viewport::-webkit-scrollbar { display: none; }
    .viewport:focus-visible { outline: 2px solid rgb(var(--primary)); outline-offset: -2px; }
    .bar, .slider {
        display: block;
        position: sticky;
        bottom: 0;
        z-index: 4;
        width: 100%;
        margin: 0;
        background: rgb(var(--background));
    }
    .bar div { height: 1px; }
    .slider { order: 1; height: 2rem; }
    @media (pointer: coarse) { .slider { height: 2.75rem; } }
    .viewport :global(table) { border-collapse: separate; border-spacing: 0; table-layout: fixed; }
    .viewport :global(thead) { position: sticky; top: 0; z-index: 2; }
    .fallback :global(thead) { position: relative; }
    .fallback :global(th) { transform: translateY(var(--header-offset, 0px)); background: inherit; }
    .viewport :global(thead th:nth-child(-n+2)) { z-index: 2; }
    .viewport :global(tbody td) { border-top: 1px solid rgb(var(--input-border)); }
    .viewport :global(tbody tr:not(.animate-pulse)) { background: rgb(var(--background)); }
    @media (hover: hover) {
        .viewport :global(tbody tr:not(.animate-pulse):hover) { background: rgb(var(--secondary-hover)); }
    }
    .viewport :global(tr > :is(:first-child, :nth-child(2))) {
        position: sticky;
        left: 0;
        z-index: 1;
        background: inherit;
    }
    .viewport :global(tr > :nth-child(2)) { left: var(--selection-width); }
    .viewport :global(td:nth-child(n+3) button) { scroll-margin-left: var(--pinned-width); }
    .viewport :global(tr > td:nth-child(n+3)) { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .left :global(tr > :nth-child(2)) { box-shadow: 6px 0 7px -5px rgb(0 0 0 / 35%); }
    .right::after {
        content: "";
        position: absolute;
        inset: 1px 1px 1px auto;
        width: 12px;
        z-index: 3;
        background: linear-gradient(to left, rgb(0 0 0 / 16%), transparent);
        pointer-events: none;
    }
</style>
