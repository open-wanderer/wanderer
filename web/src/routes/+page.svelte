<script lang="ts">
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import { goto } from "$app/navigation";
    import { page } from "$app/state";
    import {
        PUBLIC_DISABLE_SIGNUP,
        PUBLIC_PRIVATE_INSTANCE,
    } from "$app/env/public";
    import Search, {
        type SearchItem,
    } from "#lib/components/base/search.svelte";
    import EmptyStateFeed from "#lib/components/empty_states/empty_state_feed.svelte";
    import TopoCanvas from "#lib/components/home/topo_canvas.svelte";
    import FeedCard from "#lib/components/profile/feed_card.svelte";
    import TrailCard from "#lib/components/trail/trail_card.svelte";
    import {
        defaultTrailSearchAttributes,
        type Trail,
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
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
    import { announceBlocked } from "#lib/util/block_util.ts";
    import { instanceText } from "#lib/util/instance_util.ts";
    import { getIconForLocation } from "#lib/util/icon_util.ts";
    import { nextFocusId } from "#lib/util/next_focus.ts";
    import { tick, untrack } from "svelte";
    import { _, locale } from "svelte-i18n";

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

    const signupEnabled = PUBLIC_DISABLE_SIGNUP !== "true";
    // Search, trails and the map need a login on a private instance.
    const isPrivate = PUBLIC_PRIVATE_INSTANCE === "true";

    const instance = $derived(data.instance);
    const instanceName = $derived(instance?.name?.trim());
    const headline = $derived(instanceText(instance, "headline", $locale));
    const intro = $derived(
        instanceText(instance, "intro", $locale) || $_("hero_section_0_text"),
    );

    let about = $derived(sanitizeHTML(data.about));

    // Trails with a real photo come first. The server stores a generated route
    // image for trails without one, which does not count as a photo.
    const hasPhoto = (t: Trail) =>
        t.photos.some((p) => !p.startsWith("wanderer_route_placeholder_"));
    let featuredTrails = $derived.by(() => {
        const trails: Trail[] = data.trails;
        return [
            ...trails.filter(hasPhoto),
            ...trails.filter((t) => !hasPhoto(t)),
        ].slice(0, 8);
    });

    const GLYPH_APPLE =
        "M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701";
    const GLYPH_PLAY =
        "M22.018 13.298l-3.919 2.218-3.515-3.493 3.543-3.521 3.891 2.202a1.49 1.49 0 0 1 0 2.594zM1.337.924a1.486 1.486 0 0 0-.112.568v21.017c0 .217.045.419.124.6l11.155-11.087L1.337.924zm12.207 10.065l3.258-3.238L3.45.195a1.466 1.466 0 0 0-.946-.179l11.04 10.973zm0 2.067l-11 10.933c.298.036.612-.016.906-.183l13.324-7.54-3.23-3.21z";
    const GLYPH_GITHUB =
        "M12 0C5.37 0 0 5.37 0 12c0 5.3 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61-.546-1.387-1.333-1.756-1.333-1.756-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 21.795 24 17.295 24 12c0-6.63-5.37-12-12-12z";

    // Real device screenshots from docs/src/assets/guides; the middle one leads.
    const appScreens = ["search", "map_alt", "trail_detail"];

    // Beta install paths, mirrored from docs/src/pages/app.astro.
    const appInstallOptions = [
        {
            id: "ios",
            href: "https://testflight.apple.com/join/6VCR4QpV",
            glyph: GLYPH_APPLE,
            quiet: "app-store-testflight",
            label: "TestFlight",
        },
        {
            id: "play",
            href: "https://play.google.com/apps/testing/com.openwanderer.wanderer",
            glyph: GLYPH_PLAY,
            quiet: "app-store-play",
            label: "Google Play",
        },
        {
            id: "apk",
            href: "https://github.com/open-wanderer/wanderer/releases?q=app-v&expanded=true",
            glyph: GLYPH_GITHUB,
            quiet: "app-store-apk",
            label: "GitHub Releases",
        },
    ];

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
                description: `${$_("trail", { values: { n: 1 } })}${t.location.length ? ", " + t.location : ""}`,
                value: `@${t.author_name}${t.domain ? `@${t.domain}` : ""}/${t.id}`,
                icon: "route",
            }));
            const listItems = r[1].hits.map((t: ListSearchResult) => ({
                text: t.name,
                description: `${$_("list", { values: { n: 1 } })}, ${t.trails} ${$_("trail", { values: { n: t.trails } })}`,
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
    <title>Home | {instanceName || "wanderer"}</title>
</svelte:head>

<svelte:window onscroll={onScroll} />

{#snippet arrow()}
    <svg
        width="16"
        height="16"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        stroke-width="2"
        stroke-linecap="round"
        stroke-linejoin="round"
        aria-hidden="true"><path d="M5 12h14M12 5l7 7-7 7"></path></svg
    >
{/snippet}

{#snippet welcome()}
    {#if headline}
        {headline}
    {:else}
        {$_("welcome_to")}
        {#if instanceName}
            {instanceName}
        {:else}
            <span class="-tracking-[0.075em]">wanderer</span>
        {/if}
    {/if}
{/snippet}

{#snippet ctas()}
    <div class="home-ctas">
        {#if isPrivate}
            <a class="cta-primary" href="/login">{$_("login")}</a>
            {#if signupEnabled}
                <a class="cta-secondary" href="/register">{$_("register")}</a>
            {/if}
        {:else}
            {#if signupEnabled}
                <a class="cta-primary" href="/register"
                    >{$_("register")}{@render arrow()}</a
                >
            {/if}
            <a
                class={signupEnabled ? "cta-secondary" : "cta-primary"}
                href="/map">{$_("explore")}</a
            >
        {/if}
    </div>
{/snippet}

{#if page.data.user}
    <section
        class="hero grid grid-cols-1 lg:grid-cols-2 lg:px-8 gap-4 lg:gap-8"
        style="min-height: calc(100vh - 112px)"
    >
        <div
            class="flex flex-col justify-center gap-8 px-8 lg:px-24 mt-0 lg:sticky"
            style="max-height: calc(100vh - 112px); top: 112px;"
        >
            <h2 class="text-5xl sm:text-6xl lg:text-7xl font-bold">
                {@render welcome()}
            </h2>
            <h5>
                {intro}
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
    </section>
{:else}
    <div class="home">
        <section class="home-hero">
            <div class="home-canvas" aria-hidden="true">
                <TopoCanvas></TopoCanvas>
            </div>
            <div class="home-container home-hero-inner">
                <h1 class="home-display">
                    {@render welcome()}
                </h1>
                <p class="home-lede">{intro}</p>
                {#if !isPrivate}
                    <div class="home-search">
                        <Search
                            ariaLabel={$_("search-for-trails-places")}
                            onupdate={search}
                            onclick={handleSearchClick}
                            large={true}
                            clearAfterSelect={false}
                            placeholder="{$_('search-for-trails-places')}..."
                            items={searchDropdownItems}
                        ></Search>
                    </div>
                {/if}
                {@render ctas()}
            </div>
        </section>

        {#if !isPrivate}
            <section class="home-band home-trails" id="trails">
                <div class="home-container">
                    <div class="home-section-head">
                        <h2 class="home-headline">
                            {$_("explore-some-trails")}
                        </h2>
                        <a class="text-link" href="/trails"
                            >{$_("trail", { values: { n: 2 } })}{@render arrow()}</a
                        >
                    </div>
                    {#if featuredTrails.length}
                        <ul
                            class="home-trails-grid"
                            class:few={featuredTrails.length < 4}
                        >
                            {#each featuredTrails as trail (trail.id)}
                                <li>
                                    <a
                                        class="home-trail-link"
                                        href="/trail/view/@{trail.author}{trail.domain
                                            ? '@' + trail.domain
                                            : ''}/{trail.id}"
                                    >
                                        <TrailCard
                                            {trail}
                                            fullWidth
                                            selected={false}
                                            hovered={false}
                                        ></TrailCard>
                                    </a>
                                </li>
                            {/each}
                        </ul>
                    {:else}
                        <div class="home-trails-empty">
                            <p class="home-trails-empty-title">
                                {$_("no-public-trails-yet")}
                            </p>
                            <a class="text-link" href="/map"
                                >{$_("explore")}{@render arrow()}</a
                            >
                        </div>
                    {/if}
                </div>
            </section>
        {/if}

        {#if about.trim().length}
            <section class="home-band home-about" id="about">
                <div class="home-container home-about-grid">
                    <h2 class="home-headline home-about-heading">
                        {$_("about-instance", {
                            values: { host: instanceName || page.url.host },
                        })}
                    </h2>
                    <div class="home-prose">
                        {@html about}
                    </div>
                </div>
            </section>
        {/if}

        {#if !isPrivate && !instance?.hide_app_section}
            <section class="home-band home-app" id="app" aria-labelledby="app-heading">
                <div class="home-container home-app-inner">
                    <h2 class="home-app-heading" id="app-heading">
                        {$_("app-promo-heading")}
                    </h2>
                    <p class="home-app-body">
                        {$_("app-promo-body")}
                    </p>
                    <div class="store-row">
                        {#each appInstallOptions as opt (opt.id)}
                            <a
                                class="store-btn"
                                href={opt.href}
                                target="_blank"
                                rel="noopener noreferrer"
                            >
                                <svg
                                    class="store-glyph"
                                    width="22"
                                    height="22"
                                    viewBox="0 0 24 24"
                                    fill="currentColor"
                                    aria-hidden="true"><path d={opt.glyph} /></svg
                                >
                                <span class="store-btn-text">
                                    <span class="store-btn-quiet"
                                        >{$_(opt.quiet)}</span
                                    >
                                    <span class="store-btn-label"
                                        >{opt.label}</span
                                    >
                                </span>
                            </a>
                        {/each}
                    </div>
                    <div class="home-app-devices" aria-hidden="true">
                        {#each appScreens as screen (screen)}
                            <div class="app-phone">
                                <div class="app-phone-notch"></div>
                                <img
                                    class="app-phone-screen"
                                    src="/imgs/app/wanderer_app_{screen}.webp"
                                    alt=""
                                    width="640"
                                    height="1423"
                                    loading="lazy"
                                    decoding="async"
                                />
                            </div>
                        {/each}
                    </div>
                </div>
            </section>
        {/if}

        {#if !isPrivate}
            <section class="home-band home-closing" aria-labelledby="closing-heading">
                <div class="home-container home-closing-inner">
                    <h2 class="home-headline home-closing-heading" id="closing-heading">
                        {#each $_("slogan").split(/(?<=\.)\s+/) as part, i (i)}
                            <span class="home-closing-part">{part}</span>{" "}
                        {/each}
                    </h2>
                    {@render ctas()}
                    {#if !instance?.hide_hosting_note}
                        <p class="home-closing-note">
                            {$_("home-closing-note")}
                            <a
                                class="text-link"
                                href="https://wanderer.to/run/installation/quick/"
                                target="_blank"
                                rel="noopener noreferrer"
                                >{$_("run-your-own")}{@render arrow()}</a
                            >
                        </p>
                    {/if}
                </div>
            </section>
        {/if}
    </div>
{/if}

<style>
    :global(.dark) .home {
        --home-ground: #12141c;
        --home-band: #242734;
        --home-input: rgba(30, 32, 40, 0.85);
        --home-line: #374151;
        --home-text: #ffffff;
        --home-fog: #94a3b8;
        --home-cta-bg: #ffffff;
        --home-cta-fg: #12141c;
        --home-cta-hover: #e5e7eb;
        --home-ghost-line: rgba(255, 255, 255, 0.35);
        --home-ghost-hover: rgba(255, 255, 255, 0.05);
        --home-hero-gradient: linear-gradient(
            to bottom,
            #12141c 0%,
            #12141c 12%,
            #1b1e2c 62%,
            #242734 100%
        );
    }

    :global(.light) .home {
        --home-ground: #f8f9fc;
        --home-band: #eff1f6;
        --home-input: rgba(255, 255, 255, 0.9);
        --home-line: #b9c1ce;
        --home-text: #12141c;
        --home-fog: #4b5567;
        --home-cta-bg: #242734;
        --home-cta-fg: #ffffff;
        --home-cta-hover: #111827;
        --home-ghost-line: rgba(18, 20, 28, 0.3);
        --home-ghost-hover: rgba(18, 20, 28, 0.05);
        --home-hero-gradient: linear-gradient(
            to bottom,
            #ffffff 0%,
            #f8f9fc 12%,
            #eff1f6 30%,
            #e2e5ee 62%,
            #d5d9e4 100%
        );
    }

    .home {
        --home-mono: ui-monospace, SFMono-Regular, Menlo, monospace;
        --home-ease: cubic-bezier(0.33, 1, 0.68, 1);
        --home-section-y: clamp(4rem, 8vw, 7rem);
        color: var(--home-text);
        background: var(--home-ground);
        /* Run the ground under the footer's top margin and rounded corners. */
        margin-bottom: -5rem;
        padding-bottom: 5rem;
    }

    .home ::selection {
        background: var(--home-text);
        color: var(--home-ground);
    }

    .home-container {
        width: min(1280px, 100% - 2.5rem);
        margin-inline: auto;
        position: relative;
    }

    @media (min-width: 768px) {
        .home-container {
            width: min(1280px, 100% - 5rem);
        }
    }

    /* Hero */

    .home-hero {
        position: relative;
        z-index: 2;
        background: var(--home-hero-gradient);
        border-bottom: 1px solid var(--home-line);
    }

    /* Only the canvas is clipped, so the search dropdown can overflow the
       hero into the band below. */
    .home-canvas {
        position: absolute;
        inset: 0;
        overflow: hidden;
        pointer-events: none;
    }

    .home-hero-inner {
        display: flex;
        flex-direction: column;
        align-items: center;
        text-align: center;
        min-height: clamp(30rem, 64svh, 42rem);
        justify-content: center;
        padding: clamp(3.5rem, 9vw, 6rem) 0 clamp(4rem, 9vw, 6.5rem);
    }

    .home-display {
        font-size: clamp(2.75rem, 7vw, 5.25rem);
        font-weight: 700;
        line-height: 1.04;
        letter-spacing: -0.03em;
        text-wrap: balance;
    }

    .home-lede {
        margin-top: 1.25rem;
        max-width: 36rem;
        font-size: clamp(1.0625rem, 1.4vw, 1.1875rem);
        line-height: 1.65;
        color: var(--home-fog);
        text-wrap: balance;
    }

    .home-search {
        width: min(100%, 44rem);
        margin-top: 2.25rem;
        text-align: left;
    }

    .home-search :global(input) {
        width: 100%;
        min-width: 0;
        max-width: none;
        height: 4rem;
        border-radius: 8px;
        border-color: var(--home-line);
        background: var(--home-input);
        color: var(--home-text);
        font-size: 1.125rem;
        transition: border-color 0.15s ease;
    }

    .home-search :global(input::placeholder) {
        color: var(--home-fog);
        opacity: 1;
    }

    .home-search :global(input:focus) {
        border-color: var(--home-fog);
    }

    .home-search :global(input:focus-visible) {
        outline: 2px solid var(--home-fog);
        outline-offset: 3px;
    }

    .home-search :global(.fa-search) {
        color: var(--home-fog);
        font-size: 1.125rem;
    }

    .home-ctas {
        display: flex;
        flex-wrap: wrap;
        justify-content: center;
        gap: 0.75rem;
        margin-top: 1.5rem;
    }

    .cta-primary,
    .cta-secondary {
        display: inline-flex;
        align-items: center;
        justify-content: center;
        gap: 0.5rem;
        min-width: 8.5rem;
        min-height: 2.875rem;
        padding: 0.75rem 1.5rem;
        border-radius: 8px;
        font-size: 0.9375rem;
        font-weight: 600;
        white-space: nowrap;
        text-decoration: none;
        transition:
            background 0.15s ease,
            border-color 0.15s ease;
    }

    .cta-primary {
        background: var(--home-cta-bg);
        color: var(--home-cta-fg);
    }

    .cta-primary:hover {
        background: var(--home-cta-hover);
    }

    .cta-secondary {
        color: var(--home-text);
        border: 1px solid var(--home-ghost-line);
    }

    .cta-secondary:hover {
        border-color: var(--home-fog);
        background: var(--home-ghost-hover);
    }

    .cta-primary:focus-visible,
    .cta-secondary:focus-visible,
    .text-link:focus-visible,
    .store-btn:focus-visible,
    .home-trail-link:focus-visible {
        outline: 2px solid var(--home-fog);
        outline-offset: 3px;
    }

    @media (prefers-reduced-motion: no-preference) {
        .home-display,
        .home-lede,
        .home-search,
        .home-hero .home-ctas {
            animation: home-rise 0.7s var(--home-ease) backwards;
        }
        .home-lede {
            animation-delay: 0.1s;
        }
        .home-search {
            animation-delay: 0.2s;
        }
        .home-hero .home-ctas {
            animation-delay: 0.3s;
        }
    }

    @keyframes home-rise {
        from {
            opacity: 0;
            transform: translateY(14px);
        }
    }

    /* Bands */

    .home-band {
        position: relative;
        padding: var(--home-section-y) 0;
    }

    /* One scale for every section heading: about, trails, app. */
    .home-headline,
    .home-app-heading {
        font-size: clamp(2rem, 4.5vw, 3.25rem);
        font-weight: 700;
        line-height: 1.08;
        letter-spacing: -0.03em;
        text-wrap: balance;
    }

    /* About: the instance's own about text, any length or shape. */

    .home-trails + .home-about {
        border-top: 1px solid var(--home-line);
    }

    .home-about-heading {
        overflow-wrap: anywhere;
    }

    .home-about-grid {
        display: grid;
        gap: 1.5rem;
    }

    @media (min-width: 1024px) {
        .home-about-grid {
            grid-template-columns: minmax(0, 1fr) minmax(0, 1.05fr);
            gap: 2rem;
        }

        .home-about-grid .home-headline {
            position: sticky;
            top: 7rem;
            align-self: start;
        }
    }

    .home-prose {
        max-width: 68ch;
        font-size: 1.0625rem;
        line-height: 1.75;
        color: var(--home-fog);
        overflow-wrap: break-word;
    }

    .home-prose :global(> * + *) {
        margin-top: 1.125em;
    }

    .home-prose :global(:is(h1, h2, h3, h4, h5, h6)) {
        color: var(--home-text);
        font-weight: 600;
        letter-spacing: -0.02em;
        line-height: 1.25;
        text-wrap: balance;
    }

    .home-prose :global(:is(h1, h2)) {
        font-size: 1.5rem;
        margin-top: 2.25em;
    }

    .home-prose :global(:is(h3, h4, h5, h6)) {
        font-size: 1.1875rem;
        margin-top: 2em;
    }

    .home-prose :global(:is(h1, h2, h3, h4, h5, h6):first-child) {
        margin-top: 0;
    }

    .home-prose :global(:is(h1, h2, h3, h4, h5, h6) + *) {
        margin-top: 0.625em;
    }

    .home-prose :global(:is(strong, b)) {
        color: var(--home-text);
        font-weight: 600;
    }

    .home-prose :global(a) {
        color: var(--home-text);
        font-weight: 500;
        text-decoration: underline;
        text-decoration-color: var(--home-ghost-line);
        text-decoration-thickness: 1px;
        text-underline-offset: 0.25em;
        transition: text-decoration-color 0.15s ease;
    }

    .home-prose :global(a:hover) {
        text-decoration-color: currentColor;
    }

    .home-prose :global(a:focus-visible) {
        outline: 2px solid var(--home-fog);
        outline-offset: 3px;
        border-radius: 4px;
    }

    .home-prose :global(ul),
    .home-prose :global(ol) {
        padding-left: 1.5rem;
    }

    .home-prose :global(ul) {
        list-style: none;
    }

    .home-prose :global(ol) {
        list-style: decimal;
    }

    .home-prose :global(li + li) {
        margin-top: 0.5em;
    }

    .home-prose :global(ul > li) {
        position: relative;
    }

    .home-prose :global(ul > li::before) {
        content: "";
        position: absolute;
        left: -1.25rem;
        top: 0.78em;
        width: 0.625rem;
        height: 1px;
        background: var(--home-fog);
    }

    .home-prose :global(ol > li::marker) {
        font-family: var(--home-mono);
        font-size: 0.8125rem;
        color: var(--home-fog);
    }

    .home-prose :global(:is(img, video)) {
        max-width: 100%;
        height: auto;
        border-radius: 8px;
        border: 1px solid var(--home-line);
    }

    .home-prose :global(blockquote) {
        padding-left: 1.25rem;
        border-left: 1px solid var(--home-line);
        color: var(--home-text);
    }

    .home-prose :global(hr) {
        border: 0;
        border-top: 1px solid var(--home-line);
        margin: 2.5em 0;
    }

    .home-prose :global(code) {
        font-family: var(--home-mono);
        font-size: 0.875em;
        color: var(--home-text);
    }

    .home-prose :global(pre) {
        padding: 1rem 1.25rem;
        border: 1px solid var(--home-line);
        border-radius: 8px;
        background: var(--home-band);
        overflow-x: auto;
    }

    .home-prose :global(table) {
        width: 100%;
        border-collapse: collapse;
        font-size: 0.9375rem;
    }

    .home-prose :global(:is(th, td)) {
        text-align: left;
        padding: 0.5rem 0.75rem 0.5rem 0;
        border-bottom: 1px solid var(--home-line);
    }

    .home-prose :global(th) {
        color: var(--home-text);
        font-weight: 600;
    }

    /* Trails */

    .home-section-head {
        display: flex;
        flex-wrap: wrap;
        align-items: baseline;
        justify-content: space-between;
        gap: 1rem 3rem;
        margin-bottom: 2rem;
    }

    .text-link {
        display: inline-flex;
        align-items: center;
        gap: 0.375rem;
        font-size: 0.9375rem;
        font-weight: 500;
        color: var(--home-text);
        text-decoration: none;
        border-bottom: 1px solid var(--home-ghost-line);
        padding-bottom: 1px;
        transition: border-color 0.15s ease;
    }

    .text-link:hover {
        border-color: currentColor;
    }

    .home-trails-grid {
        display: grid;
        grid-template-columns: repeat(auto-fill, minmax(min(100%, 17rem), 1fr));
        gap: 1.5rem;
        list-style: none;
        margin: 0;
        padding: 0;
    }

    .home-trails-grid.few {
        grid-template-columns: repeat(
            auto-fit,
            minmax(min(100%, 17rem), 21rem)
        );
    }

    .home-trails-empty {
        display: flex;
        flex-direction: column;
        align-items: center;
        gap: 1rem;
        padding: 3rem 1.5rem;
        border: 1px dashed var(--home-line);
        border-radius: 8px;
        text-align: center;
    }

    .home-trails-empty-title {
        font-size: 1.125rem;
        font-weight: 600;
    }

    .home-trail-link {
        display: block;
        height: 100%;
        border-radius: 1rem;
    }

    .home-trail-link :global(.trail-card) {
        min-width: 0;
        transition: border-color 0.15s ease;
    }

    .home-trail-link:hover :global(.trail-card) {
        border-color: var(--home-fog);
    }

    /* App */

    .home-app {
        overflow: hidden;
        padding-bottom: 0;
        background: var(--home-band);
        border-top: 1px solid var(--home-line);
    }

    .home-app-inner {
        display: flex;
        flex-direction: column;
        align-items: center;
        text-align: center;
    }

    .home-app-heading {
        max-width: 20ch;
    }

    .home-app-body {
        margin-top: 1.25rem;
        max-width: 36rem;
        font-size: 1.0625rem;
        line-height: 1.75;
        color: var(--home-fog);
        text-wrap: balance;
    }

    .store-row {
        display: grid;
        grid-template-columns: repeat(auto-fit, minmax(12.5rem, 1fr));
        gap: 0.625rem;
        width: min(100%, 40rem);
        margin-top: 2.25rem;
    }

    /* Closing: the slogan and the hero's two actions, on the page ground. */

    .home-closing-inner {
        display: flex;
        flex-direction: column;
        align-items: center;
        text-align: center;
    }

    /* Line breaks fall between the slogan's sentences, never inside one. */
    .home-closing-part {
        display: inline-block;
    }

    .home-closing .home-ctas {
        margin-top: 2rem;
    }

    .home-closing-note {
        display: flex;
        flex-wrap: wrap;
        justify-content: center;
        align-items: baseline;
        gap: 0.25rem 0.75rem;
        margin-top: 2.5rem;
        max-width: 36rem;
        font-size: 0.9375rem;
        line-height: 1.6;
        color: var(--home-fog);
    }

    .home-app-devices {
        display: flex;
        justify-content: center;
        align-items: flex-end;
        width: 100%;
        margin-top: clamp(3rem, 6vw, 4.5rem);
    }

    .app-phone {
        position: relative;
        flex-shrink: 0;
        width: min(15rem, 36vw);
        padding: 0.5rem 0.5rem 0;
        background: #1c1c1e;
        border-radius: 2.25rem 2.25rem 0 0;
        box-shadow: 0 0 0 1px rgba(255, 255, 255, 0.14) inset;
        isolation: isolate;
    }

    .app-phone:nth-child(2) {
        z-index: 1;
        width: min(18rem, 46vw);
        margin-inline: -2.5rem;
        border-radius: 2.5rem 2.5rem 0 0;
    }

    .app-phone-notch {
        position: absolute;
        top: 0.85rem;
        left: 50%;
        transform: translateX(-50%);
        width: 4rem;
        height: 0.3rem;
        background: #3a3a3c;
        border-radius: 999px;
        z-index: 2;
    }

    .app-phone-screen {
        display: block;
        width: 100%;
        height: auto;
        aspect-ratio: 640 / 1000;
        object-fit: cover;
        object-position: top;
        border-radius: 1.8rem 1.8rem 0 0;
    }

    .app-phone:nth-child(2) .app-phone-screen {
        aspect-ratio: 640 / 1120;
        border-radius: 2rem 2rem 0 0;
    }

    @media (max-width: 640px) {
        .app-phone:not(:nth-child(2)) {
            display: none;
        }

        .app-phone:nth-child(2) {
            width: min(18rem, 72vw);
            margin-inline: 0;
        }
    }

    .store-btn {
        display: inline-flex;
        align-items: center;
        gap: 0.75rem;
        padding: 0.625rem 1rem;
        background: var(--home-cta-bg);
        color: var(--home-cta-fg);
        border-radius: 8px;
        text-align: left;
        text-decoration: none;
        transition:
            background 0.15s ease,
            transform 0.15s ease;
    }

    .store-btn:hover {
        background: var(--home-cta-hover);
        transform: translateY(-1px);
    }

    .store-glyph {
        flex-shrink: 0;
    }

    .store-btn-text {
        display: flex;
        flex-direction: column;
        align-items: flex-start;
        line-height: 1.15;
    }

    .store-btn-quiet {
        font-size: 0.75rem;
        white-space: nowrap;
        opacity: 0.72;
    }

    .store-btn-label {
        white-space: nowrap;
        font-size: 1rem;
        font-weight: 600;
        letter-spacing: -0.01em;
    }
</style>
