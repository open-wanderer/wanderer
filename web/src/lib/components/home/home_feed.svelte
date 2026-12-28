<script lang="ts">
    import type { FeedItem } from "#lib/models/feed.ts";
    import type { Settings } from "#lib/models/settings.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { feed_index, feed_timeline, type FeedTimelineScope } from "#lib/stores/feed_store.ts";
    import { HomeDiscovery } from "#lib/stores/home_discovery_store.svelte.ts";
    import { appendFeedItems, countPostedToday } from "#lib/util/feed_util.ts";
    import type { ListResult } from "pocketbase";
    import { onMount, tick, untrack, type Snippet } from "svelte";
    import { _ } from "svelte-i18n";
    import { MediaQuery } from "svelte/reactivity";
    import LoadMoreButton from "#lib/components/base/load_more_button.svelte";
    import FeedSkeleton from "./feed_skeleton.svelte";
    import FeedSpine, { type SpineInsert } from "./feed_spine.svelte";
    import NearbyTrails from "./nearby_trails.svelte";
    import SideSection from "./side_section.svelte";
    import PeopleSuggestions from "./people_suggestions.svelte";
    import MyItems from "./my_items.svelte";

    type Tab = "following" | FeedTimelineScope;

    type TabState = {
        items: FeedItem[];
        loaded: boolean;
        loading: boolean;
        failed: boolean;
        done: boolean;
        page: number;
        next: string | null;
        /** Pages loaded by scrolling since the button was last used. */
        autoPages: number;
        /** The page in flight was asked for with the button. */
        byButton: boolean;
    };

    interface Props {
        username: string;
        /** The actor id of the signed-in user. */
        actor: string;
        /** When the account was created; a day-old account is greeted as new. */
        joined?: string;
        /** The first page of the user's feed; null when it could not be loaded. */
        feed: ListResult<FeedItem> | null;
        connected: boolean;
        instanceName?: string;
        settings: Settings | null | undefined;
        searchBar: Snippet;
    }

    let { username, actor, joined, feed, connected, instanceName, settings, searchBar }: Props = $props();

    const DAY = 24 * 60 * 60 * 1000;
    let isNew = $derived(!!joined && Date.now() - new Date(joined).getTime() < DAY);

    const PER_PAGE = 10;
    // Scrolling loads this many pages after the first, then the feed waits for
    // the button so that the footer can be reached.
    const AUTO_PAGES = 2;

    function freshTab(): TabState {
        return { items: [], loaded: false, loading: false, failed: false, done: false, page: 0, next: null, autoPages: 0, byButton: false };
    }

    let tabs: Record<Tab, TabState> = $state({
        following: untrack(() =>
            feed
                ? {
                      ...freshTab(),
                      items: appendFeedItems([], feed.items),
                      loaded: true,
                      page: 1,
                      done: feed.page >= feed.totalPages,
                  }
                : freshTab(),
        ),
        local: freshTab(),
        connected: freshTab(),
    });

    // A member who follows nobody yet starts on this instance's posts.
    let selected: Tab = $state(untrack(() => (feed && tabs.following.items.length === 0 ? "local" : "following")));
    let current = $derived(tabs[selected]);

    // Anything that depends on the browser (screen width, time zone) waits
    // until after hydration, so that it cannot differ from the server's HTML.
    let mounted = $state(false);

    // Below this width the side column would sit under an endless feed, so its
    // discovery sections move into the feed instead.
    const wideQuery = new MediaQuery("min-width: 1024px");
    let wide = $derived(mounted && wideQuery.current);
    let narrow = $derived(mounted && !wideQuery.current);

    const discovery = untrack(() => new HomeDiscovery(settings, actor));

    onMount(() => {
        mounted = true;
        discovery.load();
    });

    let inserts = $derived.by((): SpineInsert[] => {
        const n = current.items.length;
        if (!narrow || n === 0) {
            return [];
        }
        return [
            { after: Math.min(2, n - 1), icon: "fa-user-group", content: people },
            { after: Math.min(7, n - 1), icon: "fa-location-dot", content: nearby },
        ];
    });

    let newToday = $derived(countPostedToday(feed?.items ?? [], actor, !mounted));

    let localLabel = $derived(instanceName || $_("this-instance"));

    let tabList = $derived<{ id: Tab; label: string }[]>([
        { id: "following", label: $_("your-feed") },
        { id: "local", label: localLabel },
        ...(connected ? [{ id: "connected" as Tab, label: $_("connected-instances") }] : []),
    ]);

    let sentinel: HTMLElement | undefined = $state();
    // Last reported by the observer, which reports only changes: a page that
    // leaves the sentinel in view would otherwise end the scrolling.
    let sentinelVisible = false;

    async function loadMore(tab: Tab, byButton = false) {
        const state = tabs[tab];
        if (state.loading || state.done) {
            return;
        }
        if (byButton) {
            state.autoPages = 0;
        } else if (state.loaded) {
            if (state.autoPages >= AUTO_PAGES) {
                return;
            }
            state.autoPages++;
        }
        state.byButton = byButton;
        state.loading = true;
        state.failed = false;
        try {
            if (tab === "following") {
                const page = await feed_index(state.page + 1, PER_PAGE);
                state.items = appendFeedItems(state.items, page.items);
                state.page = page.page;
                state.done = page.page >= page.totalPages;
            } else {
                const page = await feed_timeline(tab, state.next, PER_PAGE);
                state.items = appendFeedItems(state.items, page.items);
                state.next = page.next;
                state.done = page.next === null;
            }
        } catch (e) {
            console.error(e);
            state.failed = true;
        } finally {
            state.loaded = true;
            state.loading = false;
            state.byButton = false;
        }
        await continueIfVisible(tab);
    }

    async function continueIfVisible(tab: Tab) {
        await tick();
        const state = tabs[tab];
        if (sentinelVisible && selected === tab && !state.failed && !state.done) {
            loadMore(tab);
        }
    }

    function select(tab: Tab) {
        selected = tab;
    }

    $effect(() => {
        const tab = selected;
        untrack(() => {
            if (tabs[tab].loaded) {
                continueIfVisible(tab);
            } else {
                loadMore(tab);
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
                    loadMore(selected);
                }
            },
            { rootMargin: "600px 0px" },
        );
        observer.observe(sentinel);
        return () => observer.disconnect();
    });

    function removeTrail(trailId: string) {
        for (const state of Object.values(tabs)) {
            state.items = state.items.filter(
                (entry) =>
                    !(entry.type === "trail" && entry.item === trailId) &&
                    !(entry.type === "summit_log" && (entry.expand.item as { trail?: string }).trail === trailId),
            );
        }
    }

    function updateTrail(trail: Trail) {
        for (const [tab, state] of Object.entries(tabs) as [Tab, TabState][]) {
            state.items = state.items.flatMap((entry) => {
                if (entry.type !== "trail" || entry.item !== trail.id) {
                    return [entry];
                }
                // The other tabs show public posts only.
                if (tab !== "following" && !trail.public) {
                    return [];
                }
                return [{ ...entry, expand: { ...entry.expand, item: trail } }];
            });
        }
    }

    function onTabKeydown(e: KeyboardEvent, index: number) {
        if (e.key !== "ArrowRight" && e.key !== "ArrowLeft") {
            return;
        }
        e.preventDefault();
        const next = (index + (e.key === "ArrowRight" ? 1 : -1) + tabList.length) % tabList.length;
        select(tabList[next].id);
        document.getElementById(`home-tab-${tabList[next].id}`)?.focus();
    }
</script>

<div class="home-feed">
    <div class="home-feed-main">
        <h1 class="home-greeting">
            {$_(isNew ? "welcome-name" : "welcome-back-name", { values: { name: username } })}
        </h1>
        {#if newToday > 0}
            <p class="home-greeting-line">{$_("feed-new-today", { values: { n: newToday } })}</p>
        {/if}
        <div class="home-search">{@render searchBar()}</div>

        <div class="home-feed-head">
            <h2 class="home-feed-title">{$_("feed")}</h2>
            <div class="home-tabs" role="tablist" aria-label={$_("feed")}>
                {#each tabList as tab, i (tab.id)}
                    <button
                        id="home-tab-{tab.id}"
                        role="tab"
                        type="button"
                        aria-selected={selected === tab.id}
                        aria-controls="home-tabpanel"
                        tabindex={selected === tab.id ? 0 : -1}
                        onclick={() => select(tab.id)}
                        onkeydown={(e) => onTabKeydown(e, i)}>{tab.label}</button
                    >
                {/each}
            </div>
        </div>

        <div
            id="home-tabpanel"
            role="tabpanel"
            aria-labelledby="home-tab-{selected}"
            aria-busy={current.loading || !current.loaded}
        >
            {#if current.items.length > 0}
                <FeedSpine
                    entries={current.items}
                    {inserts}
                    utc={!mounted}
                    ontraildelete={removeTrail}
                    ontrailupdate={updateTrail}
                ></FeedSpine>
                {#if current.loading && !current.byButton}
                    <FeedSkeleton count={1}></FeedSkeleton>
                {/if}
            {:else if !current.failed && (!current.loaded || current.loading)}
                <FeedSkeleton></FeedSkeleton>
            {:else if current.loaded && !current.loading && !current.failed}
                {#if selected === "following"}
                    <div class="home-empty">
                        <h3>{$_("empty-feed")}</h3>
                        <p>{$_("feed-empty-following")}</p>
                        <div class="home-empty-actions">
                            <a class="home-btn primary" href="/trail/edit/new" data-sveltekit-reload>{$_("new-trail")}</a>
                            <a class="home-btn" href="/settings/export">{$_("feed-import-trails")}</a>
                            <button class="home-btn" type="button" onclick={() => select("local")}
                                >{instanceName
                                    ? $_("feed-see-instance", { values: { instance: instanceName } })
                                    : $_("feed-see-this-instance")}</button
                            >
                        </div>
                    </div>
                {:else}
                    <p class="home-feed-note">{$_("feed-empty-public")}</p>
                {/if}
                {#if narrow}
                    <div class="home-inline-sections">
                        {@render people()}
                        {@render nearby()}
                    </div>
                {/if}
            {/if}

            <div
                bind:this={sentinel}
                class="home-feed-end"
                class:finished={current.done && current.items.length > 0 && !current.loading && !current.failed}
                aria-live="polite"
            >
                {#if current.failed || current.byButton || (!current.done && current.autoPages >= AUTO_PAGES)}
                    <LoadMoreButton
                        loading={current.loading}
                        failed={current.failed}
                        loadingLabel="{$_('loading')}…"
                        error={$_("feed-load-failed")}
                        onclick={() => loadMore(selected, true)}
                    />
                {:else if current.loading}
                    <span class="sr-only">{$_("loading")}…</span>
                {:else if current.done && current.items.length > 0}
                    <span class="home-feed-finish" aria-hidden="true"><i class="fa fa-fw fa-flag-checkered"></i></span>
                    <span>{$_("feed-caught-up")}</span>
                {/if}
            </div>
        </div>
    </div>

    {#if wide}
        <aside class="home-feed-side">
            <MyItems {username} {actor}></MyItems>
            {@render nearby()}
            {@render people()}
        </aside>
    {/if}
</div>

{#snippet nearby()}
    {#if discovery.nearbyEnabled}
        <NearbyTrails nearby={discovery.nearby}></NearbyTrails>
    {:else}
        <SideSection id="nearby" title={$_("near-you")}>
            <p class="side-note">{$_("near-you-off")}</p>
            <a class="side-link" href="/settings/privacy#nearby">{$_("near-you-enable")}</a>
        </SideSection>
    {/if}
{/snippet}

{#snippet people()}
    <PeopleSuggestions {discovery}></PeopleSuggestions>
{/snippet}

<style>
    :global(.dark) .home-feed {
        --home-surface: #1e2028;
        --home-route-ground: #171a23;
        --home-finish: #4ade80;
    }

    :global(.light) .home-feed {
        --home-surface: #ffffff;
        --home-route-ground: #eff1f6;
        --home-finish: #16a34a;
    }

    .home-feed {
        width: min(80rem, 100% - 1.5rem);
        margin-inline: auto;
        padding: 2.5rem 0 4rem;
        display: grid;
        grid-template-columns: minmax(0, 1fr);
        gap: 3rem;
    }

    @media (min-width: 640px) {
        .home-feed {
            width: min(80rem, 100% - 3rem);
        }
    }

    @media (min-width: 1024px) {
        .home-feed {
            grid-template-columns: minmax(0, 1fr) 18.75rem;
            gap: 4.5rem;
        }

        .home-feed-side {
            position: sticky;
            top: 7.5rem;
            align-self: start;
        }
    }

    .home-feed-end.finished::before {
        content: "";
        position: absolute;
        left: 0.8125rem;
        top: 0;
        height: 50%;
        width: 2px;
        background: var(--home-line);
    }

    .home-feed-finish {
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

    .home-greeting {
        font-size: clamp(2rem, 4vw, 2.5rem);
        font-weight: 700;
        letter-spacing: -0.03em;
        line-height: 1.08;
        text-wrap: balance;
    }

    .home-greeting-line {
        margin-top: 0.5rem;
        color: var(--home-fog);
        font-size: 1rem;
    }

    .home-search {
        margin-top: 1.5rem;
    }

    .home-search :global(input) {
        width: 100%;
        min-width: 0;
        max-width: none;
        border-radius: 0.5rem;
        border-color: var(--home-line);
        background: var(--home-input);
        color: var(--home-text);
    }

    .home-search :global(input::placeholder) {
        color: var(--home-fog);
        opacity: 1;
    }

    .home-search :global(input:focus) {
        border-color: var(--home-fog);
    }

    .home-search :global(.fa-search) {
        color: var(--home-fog);
    }

    .home-feed-head {
        display: flex;
        flex-wrap: wrap;
        justify-content: space-between;
        align-items: center;
        gap: 0.75rem;
        margin: 2.25rem 0 1.25rem;
    }

    .home-feed-title {
        font-size: 1.25rem;
        font-weight: 600;
        letter-spacing: -0.01em;
    }

    .home-tabs {
        display: flex;
        border: 1px solid var(--home-line);
        border-radius: 0.5rem;
        overflow: hidden;
        max-width: 100%;
    }

    .home-tabs button {
        padding: 0.4375rem 0.875rem;
        font-size: 0.8125rem;
        font-weight: 500;
        color: var(--home-fog);
        white-space: nowrap;
        overflow: hidden;
        text-overflow: ellipsis;
        max-width: 14rem;
    }

    .home-tabs button + button {
        border-left: 1px solid var(--home-line);
    }

    .home-tabs button:hover {
        color: var(--home-text);
    }

    .home-tabs button[aria-selected="true"] {
        background: var(--home-band);
        color: var(--home-text);
    }

    .home-tabs button:focus-visible {
        outline: 2px solid var(--home-text);
        outline-offset: -2px;
    }

    .home-empty {
        border: 1px dashed var(--home-line);
        border-radius: 0.5rem;
        padding: 1.5rem;
    }

    .home-empty h3 {
        font-size: 1.125rem;
        font-weight: 600;
    }

    .home-empty p {
        margin-top: 0.25rem;
        color: var(--home-fog);
        max-width: 60ch;
    }

    .home-empty-actions {
        display: flex;
        flex-wrap: wrap;
        gap: 0.5rem;
        margin-top: 1.25rem;
    }

    .home-btn {
        display: inline-flex;
        align-items: center;
        min-height: 2.5rem;
        padding: 0 1rem;
        border: 1px solid var(--home-line);
        border-radius: 0.5rem;
        font-size: 0.875rem;
        font-weight: 600;
        color: var(--home-text);
    }

    .home-btn:hover {
        background: var(--home-ghost-hover);
    }

    .home-btn.primary {
        background: var(--home-cta-bg);
        border-color: var(--home-cta-bg);
        color: var(--home-cta-fg);
    }

    .home-btn.primary:hover {
        background: var(--home-cta-hover);
    }

    .home-feed-note {
        color: var(--home-fog);
    }

    .home-inline-sections {
        display: grid;
        gap: 2rem;
        margin-top: 2.5rem;
    }

    .home-feed-end {
        position: relative;
        display: flex;
        align-items: center;
        gap: 0.75rem;
        min-height: 3rem;
        padding-left: 2.75rem;
        font-size: 0.875rem;
        color: var(--home-fog);
    }

    .home-feed-side {
        display: grid;
        grid-template-columns: minmax(0, 1fr);
        min-width: 0;
        gap: 2rem;
        align-content: start;
    }

    .home-feed :global(.skel) {
        display: block;
        border-radius: 0.25rem;
        background: var(--home-band);
        animation: home-skel-pulse 1.6s ease-in-out infinite;
    }

    @keyframes -global-home-skel-pulse {
        50% {
            opacity: 0.5;
        }
    }

    @media (prefers-reduced-motion: reduce) {
        .home-feed :global(.skel) {
            animation: none;
        }
    }

    .home-feed :global(.side-note) {
        font-size: 0.875rem;
        color: var(--home-fog);
        margin-bottom: 0.5rem;
    }

    .home-feed :global(.side-link) {
        display: inline-block;
        margin-top: 0.625rem;
        font-size: 0.8125rem;
        font-weight: 600;
        color: var(--home-text);
        text-decoration: underline;
        text-underline-offset: 0.2em;
    }

    .home-feed :global(.side-list > li) {
        border-bottom: 1px solid var(--home-line);
    }

    .home-feed :global(.side-row) {
        display: flex;
        align-items: center;
        gap: 0.75rem;
        padding: 0.625rem 0;
        color: var(--home-text);
    }

    .home-feed :global(.side-row-text) {
        display: flex;
        flex-direction: column;
        min-width: 0;
    }

    .home-feed :global(.side-row-title) {
        font-size: 0.875rem;
        font-weight: 600;
        overflow: hidden;
        text-overflow: ellipsis;
        white-space: nowrap;
    }

    .home-feed :global(.side-row-meta) {
        font-size: 0.8125rem;
        color: var(--home-fog);
        font-variant-numeric: tabular-nums;
    }

    @media (max-width: 640px) {
        .home-feed-end {
            padding-left: 2.25rem;
        }

        .home-feed-end.finished::before {
            left: 0.625rem;
        }

        .home-feed-finish {
            width: 1.375rem;
            height: 1.375rem;
            font-size: 0.5625rem;
        }
    }
</style>
