<script lang="ts">
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import { goto } from "$app/navigation";
    import { page } from "$app/state";
    import emptyStateTrailDark from "#lib/assets/svgs/empty_states/empty_state_trail_dark.svg";
    import emptyStateTrailLight from "#lib/assets/svgs/empty_states/empty_state_trail_light.svg";
    import Search, {
        type SearchItem,
    } from "#lib/components/base/search.svelte";
    import EmptyStateFeed from "#lib/components/empty_states/empty_state_feed.svelte";
    import FeedCard from "#lib/components/profile/feed_card.svelte";
    import Scene from "#lib/components/3D/scene.svelte";
    import TrailCard from "#lib/components/trail/trail_card.svelte";
    import {
        defaultTrailSearchAttributes,
        type TrailSearchResult,
    } from "#lib/models/trail.ts";
    import type { Block } from "#lib/models/block.ts";
    import {
        feed_index,
        feed_reload,
        feed_remove_author,
    } from "#lib/stores/feed_store.ts";
    import {
        searchActors,
        searchMulti,
        type ListSearchResult,
        type LocationSearchResult,
    } from "#lib/stores/search_store.ts";
    import { theme } from "#lib/stores/theme_store.ts";
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
    import { announceBlocked } from "#lib/util/block_util.ts";
    import { getIconForLocation } from "#lib/util/icon_util.ts";
    import { nextFocusId } from "#lib/util/next_focus.ts";
    import { Canvas } from "@threlte/core";
    import { marked } from "marked";
    import { onMount, tick, untrack } from "svelte";
    import { _ } from "svelte-i18n";
    import StarSky from "#lib/components/3D/star_sky.svelte";
    import { fade } from "svelte/transition";

    let { data } = $props();

    let searchDropdownItems: SearchItem[] = $state([]);

    let feed = $state(untrack(() => data.feed));

    let pagination = $derived({
        page: feed.page,
        totalPages: feed.totalItems,
    });

    // Holds back scrolling while a page is requested and while the feed reloads after a block.
    let loading: boolean = false;
    let pageRequest: Promise<void> | undefined;
    let feedColumn: HTMLElement | undefined = $state();

    let about: string = $state("");

    onMount(async () => {
        try {
            const markdownResponse = await fetch("/md/about.md");
            if (markdownResponse.ok) {
                const text = await markdownResponse.text();
                about = await marked.parse(text);
            }
        } catch (e) {
            console.warn(e);
        }
    });

    async function search(q: string) {
        if (q.startsWith("@")) {
            const actors = await searchActors(q);
            searchDropdownItems = actors.map((a) => ({
                text: a.username,
                description: `@${a.preferred_username}${a.is_local ? "" : "@" + a.domain}`,
                value: a,
                icon:
                    a.icon ||
                    `https://api.dicebear.com/7.x/initials/svg?seed=${a.preferred_username}&backgroundType=gradientLinear`,
            }));
        } else {
            const r = await searchMulti({
                queries: [
                    {
                        indexUid: "trails",
                        attributesToRetrieve: defaultTrailSearchAttributes,
                        q: q,
                        limit: 3,
                    },
                    {
                        indexUid: "lists",
                        q: q,
                        limit: 3,
                    },
                    {
                        indexUid: "locations",
                        q: q,
                        limit: 5,
                    },
                ],
            });
            const trailItems = r[0].hits.map((t: TrailSearchResult) => ({
                text: t.name,
                description: `Trail ${t.location.length ? ", " + t.location : ""}`,
                value: `@${t.author_name}${t.domain ? `@${t.domain}` : ""}/${t.id}`,
                icon: "route",
            }));
            const listItems = r[1].hits.map((t: ListSearchResult) => ({
                text: t.name,
                description: `List, ${t.trails} ${$_("trail", { values: { n: t.trails } })}`,
                value: `@${t.author_name}${t.domain ? `@${t.domain}` : ""}/${t.id}`,
                icon: "layer-group",
            }));
            const cityItems = r[2].hits.map((c: LocationSearchResult) => ({
                text: c.name,
                description: c.description,
                value: c,
                icon: getIconForLocation(c),
            }));

            searchDropdownItems = [...trailItems, ...listItems, ...cityItems];
        }
    }

    function handleSearchClick(item: SearchItem) {
        if (item.icon == "route") {
            goto(`/trail/view/${item.value}`);
        } else if (item.icon == "layer-group") {
            goto(`/lists/${item.value}`);
        } else if (item.value.preferred_username) {
            goto(
                `/profile/@${item.value.preferred_username}${item.value.is_local ? "" : "@" + item.value.domain}`,
            );
        } else {
            goto(`/map?lat=${item.value.lat}&lon=${item.value.lon}`);
        }
    }

    async function onScroll(e: Event) {
        if (!page.data.user) {
            return;
        }
        if (
            window.innerHeight + window.scrollY >=
                0.8 * document.body.offsetHeight &&
            pagination.page !== pagination.totalPages &&
            !loading
        ) {
            loading = true;
            pageRequest = loadNextPage();
            try {
                await pageRequest;
            } catch (e) {
                console.error(e);
            } finally {
                pageRequest = undefined;
                loading = false;
            }
        }
    }

    async function loadNextPage() {
        feed = await feed_index(feed.page + 1);
    }

    function shownIds() {
        return feed.items.filter((f) => f.expand?.item).map((f) => f.id);
    }

    function acctOf(authorId: string, itemId: string): string {
        const rows = [
            ...feed.items.filter((f) => f.id === itemId),
            ...feed.items.filter((f) => f.expand?.item?.author === authorId),
        ];
        for (const row of rows) {
            try {
                return handleFromRecordWithIRI(row.expand.item);
            } catch {
                continue;
            }
        }
        return "";
    }

    async function focusAfterBlock(before: string[], opener: string) {
        await tick();
        const id = nextFocusId(before, shownIds(), opener);
        const card = id
            ? feedColumn?.querySelector<HTMLElement>(
                  `[data-feed-item="${CSS.escape(id)}"] [data-feed-link]`,
              )
            : null;
        (card ?? feedColumn)?.focus();
    }

    // Reloads run one after the other, so an answer never overwrites a newer one,
    // and an author blocked while a reload was on its way stays gone.
    let reloads: Promise<void> = Promise.resolve();
    let reloadsPending = 0;
    const blockedHere = new Set<string>();

    function reloadFeed() {
        reloadsPending++;
        reloads = reloads
            .then(async () => {
                const answer = await feed_reload(feed.page);
                let items = answer.items;
                for (const id of blockedHere) items = feed_remove_author(id);
                feed = { ...answer, items };
            })
            .catch(() => {
                // The cards removed after the block stay removed.
            })
            .finally(() => reloadsPending--);
        return reloads;
    }

    // Blocking somebody removes their cards at once. The other cards stay while
    // the feed is loaded again in one request, so paging goes on from the right
    // place.
    async function handleBlocked(block: Block, itemId: string) {
        const authorId = block.blocked;
        const acct = acctOf(authorId, itemId);
        loading = true;
        try {
            await pageRequest?.catch(() => {});
            // The page request that was running has released the hold by now.
            loading = true;

            const before = shownIds();
            blockedHere.add(authorId);
            feed = { ...feed, items: feed_remove_author(authorId) };
            announceBlocked(acct);
            await focusAfterBlock(before, itemId);

            await reloadFeed();
            await tick();
            if (
                !document.activeElement ||
                document.activeElement === document.body
            ) {
                feedColumn?.focus();
            }
        } finally {
            loading = reloadsPending > 0;
        }
    }
</script>

<svelte:head>
    <title>Home | wanderer</title>
</svelte:head>

<svelte:window onscroll={onScroll} />

<section
    class="hero grid grid-cols-1 lg:grid-cols-2 lg:px-8 gap-4 lg:gap-8"
    style="min-height: calc(100vh - 112px)"
>
    <div
        class="flex flex-col justify-center gap-8 px-8 lg:px-24 mt-0 lg:sticky"
        style="max-height: calc(100vh - 112px); top: 112px;"
    >
        <h2 class="text-5xl sm:text-6xl lg:text-7xl font-bold">
            {$_("welcome_to")} <span class="-tracking-[0.075em]">wanderer</span>
        </h2>
        <h5>
            {$_("hero_section_0_text")}
        </h5>
        <Search
            onupdate={search}
            onclick={handleSearchClick}
            large={true}
            clearAfterSelect={false}
            placeholder="{$_('search-for-trails-places')}..."
            items={searchDropdownItems}
        ></Search>
    </div>
    {#if page.data.user}
        <div
            class="space-y-2 focus:outline-none"
            tabindex="-1"
            bind:this={feedColumn}
        >
            {#if feed.items.length === 0}
                <EmptyStateFeed></EmptyStateFeed>
            {/if}
            {#each feed.items as f (f.id)}
                {#if f.expand?.item}
                    <FeedCard feedItem={f} onblocked={handleBlocked}></FeedCard>
                {/if}
            {/each}
        </div>
    {/if}
</section>
{#if !page.data.user}
    <div
        class="hidden lg:block w-full fixed top-[112px] -z-10"
        style="min-height: calc(100vh - 112px)"
    >
        <div class="invisible dark:visible">
            <StarSky></StarSky>
        </div>
        <div class="absolute h-full w-[60%] left-[40%]">
            <Canvas toneMapping={0}>
                <Scene></Scene>
            </Canvas>
            {#if $theme === "light"}
                <enhanced:img
                    class="absolute top-1/2 -translate-y-1/2 left-1/2 -translate-x-1/2 max-h-3/4"
                    src="/static/models/wanderer_diorama_light.png"
                    alt="wanderer Diorama"
                />
            {:else}
                <enhanced:img
                    class="absolute top-1/2 -translate-y-1/2 left-1/2 -translate-x-1/2 max-h-3/4"
                    src="/static/models/wanderer_diorama_dark.png"
                    alt="wanderer Diorama"
                />
            {/if}
        </div>
    </div>
    <section class="lg:px-8 lg:max-w-1/2 mb-24" id="about">
        <div class="px-8 lg:px-24">
            <h2 class="text-4xl lg:text-5xl font-bold mt-1 mb-8">
                {$_("about")}
            </h2>
            <div class="prose dark:prose-invert">
                {@html sanitizeHTML(about)}
            </div>
        </div>
    </section>
    <section class="lg:px-8 lg:max-w-1/2 mb-24" id="trails">
        <div class="px-8 lg:px-24 space-y-4">
            <h2 class="text-4xl lg:text-5xl font-bold">
                {$_("explore-some-trails")}
            </h2>
            <h5>
                {$_("hero_section_1_text")}
            </h5>
            {#if data.trails.length == 0}
                <img
                    style="width: min(450px, 100%)"
                    class="rounded-md"
                    src={$theme === "light"
                        ? emptyStateTrailLight
                        : emptyStateTrailDark}
                    alt="Empty state"
                />
            {:else}
                {#each data.trails as trail}
                    <a
                        class="w-full block"
                        href="/trail/view/@{trail.author}{trail.domain
                            ? '@' + trail.domain
                            : ''}/{trail.id}"
                    >
                        <TrailCard
                            {trail}
                            fullWidth
                            selected={false}
                            hovered={false}
                        ></TrailCard></a
                    >
                {/each}
            {/if}
        </div>
    </section>
    <section id="get-started" class="lg:px-8 lg:max-w-1/2 mb-24">
        <div class="px-8 lg:px-24 space-y-4 text-center">
            <h2 class="text-4xl lg:text-5xl font-bold">{$_("get-started")}</h2>
            <p>{$_("ready-to-join")}?</p>
            <a
                class="inline-block btn-primary btn-large"
                href="/login"
                role="button">Signup or Login</a
            >
        </div>
    </section>
{/if}
