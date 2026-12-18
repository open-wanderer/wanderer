<script lang="ts">
    import type { FeedPager } from "#lib/stores/feed_pager.svelte.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { tick, untrack, type Snippet } from "svelte";
    import { _ } from "svelte-i18n";
    import LoadMoreButton from "#lib/components/base/load_more_button.svelte";
    import FeedSkeleton from "./feed_skeleton.svelte";
    import FeedSpine, { type SpineInsert } from "./feed_spine.svelte";

    interface Props {
        pager: FeedPager;
        inserts?: SpineInsert[];
        /** See FeedSpine. */
        utc?: boolean;
        /** Shown once the feed has loaded and is empty. */
        empty: Snippet;
        ontraildelete?: (trailId: string) => void;
        ontrailupdate?: (trail: Trail) => void;
    }

    let { pager, inserts = [], utc = false, empty, ontraildelete, ontrailupdate }: Props = $props();

    let sentinel: HTMLElement | undefined = $state();
    // Last reported by the observer, which reports only changes: a page that
    // leaves the sentinel in view would otherwise end the scrolling.
    let sentinelVisible = false;

    async function loadMore(p: FeedPager, byButton = false) {
        // A page in flight finishes the work itself; calling again would loop
        // on microtasks and never let the request complete.
        if (p.loading || p.done || (!byButton && p.paused)) {
            return;
        }
        await p.loadMore(byButton);
        await tick();
        if (sentinelVisible && pager === p && !p.failed && !p.done) {
            loadMore(p);
        }
    }

    // A feed shown for the first time loads its first page; one shown again
    // continues if its end is already in view.
    $effect(() => {
        const p = pager;
        untrack(() => {
            if (!p.loaded) {
                loadMore(p);
            } else if (sentinelVisible && !p.failed && !p.done) {
                loadMore(p);
            }
        });
    });

    $effect(() => {
        if (!sentinel) {
            return;
        }
        const observer = new IntersectionObserver(
            (entries) => {
                sentinelVisible = entries[entries.length - 1].isIntersecting;
                if (sentinelVisible) {
                    untrack(() => loadMore(pager));
                }
            },
            { rootMargin: "600px 0px" },
        );
        observer.observe(sentinel);
        return () => observer.disconnect();
    });
</script>

<div class="feed-timeline" aria-busy={pager.loading || !pager.loaded}>
    {#if pager.items.length > 0}
        <FeedSpine entries={pager.items} {inserts} {utc} {ontraildelete} {ontrailupdate}></FeedSpine>
        {#if pager.loading && !pager.byButton}
            <FeedSkeleton count={1}></FeedSkeleton>
        {/if}
    {:else if !pager.failed && (!pager.loaded || pager.loading)}
        <FeedSkeleton></FeedSkeleton>
    {:else if !pager.failed}
        {@render empty()}
    {/if}

    <div
        bind:this={sentinel}
        class="feed-end"
        class:finished={pager.done && pager.items.length > 0 && !pager.loading && !pager.failed}
        aria-live="polite"
    >
        {#if pager.failed || pager.byButton || pager.paused}
            <LoadMoreButton
                loading={pager.loading}
                failed={pager.failed}
                loadingLabel="{$_('loading')}…"
                error={$_("feed-load-failed")}
                onclick={() => loadMore(pager, true)}
            />
        {:else if pager.loading}
            <span class="sr-only">{$_("loading")}…</span>
        {:else if pager.done && pager.items.length > 0}
            <span class="feed-finish" aria-hidden="true"><i class="fa fa-fw fa-flag-checkered"></i></span>
            <span>{$_("feed-caught-up")}</span>
        {/if}
    </div>
</div>

<style>
    .feed-end {
        position: relative;
        display: flex;
        align-items: center;
        gap: 0.75rem;
        min-height: 3rem;
        padding-left: 2.75rem;
        font-size: 0.875rem;
        color: var(--home-fog);
    }

    .feed-end.finished::before {
        content: "";
        position: absolute;
        left: 0.8125rem;
        top: 0;
        height: 50%;
        width: 2px;
        background: var(--home-line);
    }

    .feed-finish {
        position: absolute;
        z-index: 1;
        left: 0;
        width: 1.75rem;
        height: 1.75rem;
        display: grid;
        place-items: center;
        border-radius: 9999px;
        background: var(--home-ground);
        border: 1px solid var(--home-finish);
        color: var(--home-finish);
        font-size: 0.6875rem;
    }

    @media (max-width: 640px) {
        .feed-end {
            padding-left: 2.25rem;
        }

        .feed-end.finished::before {
            left: 0.625rem;
        }

        .feed-finish {
            width: 1.375rem;
            height: 1.375rem;
            font-size: 0.5625rem;
        }
    }
</style>
