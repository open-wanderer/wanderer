<script lang="ts">
    import { onMount, tick, type Snippet } from "svelte";
    import { _ } from "svelte-i18n";

    let { children }: { children: Snippet } = $props();
    let wrapper: HTMLDivElement;
    let viewport: HTMLDivElement;
    let bar: HTMLDivElement;
    let slider: HTMLInputElement | undefined = $state();
    let contentWidth = $state(0);
    let overflow = $state(0);
    let position = $state(0);
    let barHeight = $state(0);

    function sync(source: HTMLElement, target: HTMLElement) {
        position = source.scrollLeft;
        if (target.scrollLeft !== position) target.scrollLeft = position;
    }

    onMount(() => {
        const table = viewport.querySelector("table")!;
        const header = table.tHead!;

        // The horizontal scrollport traps CSS sticky on the vertical axis too.
        // Move the real header within the table; /trails scrolls its navbar away.
        function pinHeader() {
            const bounds = table.getBoundingClientRect();
            const offset = Math.max(0, Math.min(-bounds.top, bounds.height - header.offsetHeight));
            // WebKit paints sticky body cells over a transformed thead.
            // Move the header cells themselves so the pinned pair stays on top.
            header.style.setProperty("--header-offset", `${offset}px`);
            // Round the visible edges, including the scroll shadow and rows behind the header.
            wrapper.style.clipPath = offset ? `inset(${offset}px 0 0 round var(--radius-xl) var(--radius-xl) 0 0)` : "";
        }

        // Native focus scrolling does not account for the translated header or
        // the sticky scrollbar. Measure after the browser has scrolled to focus.
        let focusFrame: number;
        function revealFocus(event: FocusEvent) {
            const target = event.target;
            if (!(target instanceof HTMLElement) || !target.closest("tbody")) return;
            cancelAnimationFrame(focusFrame);
            focusFrame = requestAnimationFrame(() => {
                if (document.activeElement !== target) return;
                pinHeader();
                const bounds = target.getBoundingClientRect();
                const top = header.rows[0].cells[0].getBoundingClientRect().bottom + 4;
                const bottom = (slider ?? bar).getBoundingClientRect().top - 4;
                if (bounds.top < top) window.scrollBy(0, bounds.top - top);
                else if (bounds.bottom > bottom) window.scrollBy(0, bounds.bottom - bottom);
            });
        }

        async function measure() {
            contentWidth = viewport.scrollWidth;
            overflow = contentWidth - viewport.clientWidth;
            pinHeader();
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
        window.addEventListener("scroll", pinHeader, { passive: true });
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

<div bind:this={wrapper} class={["frame border border-input-border rounded-xl", { left: position > 0, right: position < overflow - 1 }]}>
    <!-- Overlay scrollbars reserve no height. Keep the alternative before the rows in tab order. -->
    {#if overflow > 0 && barHeight <= 1}
        <input bind:this={slider} class="slider accent-primary" type="range" aria-label={$_("table-scroll-horizontal")}
            min="0" max={overflow} value={position}
            oninput={event => viewport.scrollLeft = event.currentTarget.valueAsNumber} />
    {/if}
    <!-- svelte-ignore a11y_no_noninteractive_tabindex (keyboard scrolling) -->
    <div class="viewport" role="region" aria-label={$_("table")} tabindex="0"
        bind:this={viewport} onscroll={() => sync(viewport, bar)}>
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
    }
    .viewport, .bar { overflow-x: auto; overflow-y: hidden; }
    .viewport { scrollbar-width: none; }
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
    .viewport :global(table) { border-collapse: separate; border-spacing: 0; width: 100%; }
    .viewport :global(thead) { position: relative; z-index: 2; }
    .viewport :global(th) { transform: translateY(var(--header-offset, 0px)); background: inherit; }
    .viewport :global(thead th:nth-child(-n+2)) { z-index: 2; }
    .viewport :global(tbody td) { border-top: 1px solid rgb(var(--input-border)); }
    .viewport :global(tbody tr:not(.animate-pulse):not(:hover)) { background: rgb(var(--background)); }
    .viewport :global(tr > :is(:first-child, :nth-child(2))) {
        position: sticky;
        left: 0;
        z-index: 1;
        background: inherit;
    }
    .viewport :global(th:first-child) { width: 3rem; }
    .viewport :global(tr > :nth-child(2)) {
        left: 3rem;
        width: min(25%, 45cqw);
        min-width: min(16rem, 45cqw);
        max-width: 45cqw;
    }
    .viewport :global(tr > :nth-child(n+3)) { white-space: nowrap; min-width: 6rem; }
    .left :global(tr > :nth-child(2)) { box-shadow: 6px 0 7px -5px rgb(0 0 0 / 35%); }
    .right::after {
        content: "";
        position: absolute;
        inset: 0 0 0 auto;
        width: 12px;
        z-index: 3;
        background: linear-gradient(to left, rgb(0 0 0 / 16%), transparent);
        pointer-events: none;
    }
</style>
