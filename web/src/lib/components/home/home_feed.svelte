<script lang="ts">
    import type { FeedItem } from "#lib/models/feed.ts";
    import type { Settings } from "#lib/models/settings.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { feed_index, feed_timeline, type FeedTimelineScope } from "#lib/stores/feed_store.ts";
    import { HomeDiscovery } from "#lib/stores/home_discovery_store.svelte.ts";
    import { FeedPager } from "#lib/stores/feed_pager.svelte.ts";
    import { countPostedToday } from "#lib/util/feed_util.ts";
    import type { ListResult } from "pocketbase";
    import { onMount, untrack, type Snippet } from "svelte";
    import { _ } from "svelte-i18n";
    import { MediaQuery } from "svelte/reactivity";
    import { type SpineInsert } from "./feed_spine.svelte";
    import FeedTimeline from "./feed_timeline.svelte";
    import "./feed_theme.css";
    import NearbyTrails from "./nearby_trails.svelte";
    import SideSection from "./side_section.svelte";
    import PeopleSuggestions from "./people_suggestions.svelte";
    import MyItems from "./my_items.svelte";

    type Tab = "following" | FeedTimelineScope;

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

    function followingPager(first: ListResult<FeedItem> | null) {
        let page = first?.page ?? 0;
        return new FeedPager(
            async () => {
                const next = await feed_index(page + 1, PER_PAGE);
                page = next.page;
                return { items: next.items, done: next.page >= next.totalPages };
            },
            first ? { items: first.items, done: first.page >= first.totalPages } : undefined,
        );
    }

    function timelinePager(scope: FeedTimelineScope) {
        let cursor: string | null = null;
        return new FeedPager(async () => {
            const next = await feed_timeline(scope, cursor, PER_PAGE);
            cursor = next.next;
            return { items: next.items, done: next.next === null };
        });
    }

    const pagers: Record<Tab, FeedPager> = untrack(() => ({
        following: followingPager(feed),
        local: timelinePager("local"),
        connected: timelinePager("connected"),
    }));

    // A member who follows nobody yet starts on this instance's posts.
    let selected: Tab = $state(untrack(() => (feed && pagers.following.items.length === 0 ? "local" : "following")));
    let current = $derived(pagers[selected]);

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

    function select(tab: Tab) {
        selected = tab;
    }

    function removeTrail(trailId: string) {
        for (const pager of Object.values(pagers)) {
            pager.removeTrail(trailId);
        }
    }

    function updateTrail(trail: Trail) {
        for (const [tab, pager] of Object.entries(pagers) as [Tab, FeedPager][]) {
            // The other tabs show public posts only.
            pager.updateTrail(trail, tab !== "following");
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

<div class="home-feed feed-theme">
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
            <div class="home-tabs feed-tabs" role="tablist" aria-label={$_("feed")}>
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

        <div id="home-tabpanel" role="tabpanel" aria-labelledby="home-tab-{selected}">
            <FeedTimeline
                pager={current}
                {inserts}
                utc={!mounted}
                ontraildelete={removeTrail}
                ontrailupdate={updateTrail}
            >
                {#snippet empty()}
                    {#if selected === "following"}
                        <div class="home-empty">
                            <h3>{$_("empty-feed")}</h3>
                            <p>{$_("feed-empty-following")}</p>
                            <div class="home-empty-actions">
                                <a class="feed-btn primary" href="/trail/edit/new" data-sveltekit-reload>{$_("new-trail")}</a>
                                <a class="feed-btn" href="/settings/export">{$_("feed-import-trails")}</a>
                                <button class="feed-btn" type="button" onclick={() => select("local")}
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
                {/snippet}
            </FeedTimeline>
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

    .home-feed-note {
        color: var(--home-fog);
    }

    .home-inline-sections {
        display: grid;
        gap: 2rem;
        margin-top: 2.5rem;
    }

    .home-feed-side {
        display: grid;
        grid-template-columns: minmax(0, 1fr);
        min-width: 0;
        gap: 2rem;
        align-content: start;
    }

</style>
