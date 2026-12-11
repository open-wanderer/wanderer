<script lang="ts">
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import { goto } from "$app/navigation";
    import { page } from "$app/state";
    import emptyStateTrailDark from "#lib/assets/svgs/empty_states/empty_state_trail_dark.svg";
    import emptyStateTrailLight from "#lib/assets/svgs/empty_states/empty_state_trail_light.svg";
    import BlockedGate from "#lib/components/blocked_gate.svelte";
    import FeedCard from "#lib/components/profile/feed_card.svelte";
    import type { FeedItem } from "#lib/models/feed.ts";
    import type { ListFilter } from "#lib/models/list.ts";

    import {
        profile_feed_index,
        profile_lists_index,
    } from "#lib/stores/profile_store.ts";
    import { theme } from "#lib/stores/theme_store.ts";
    import { trails_show } from "#lib/stores/trail_store.ts";
    import { showBlockedNotice } from "#lib/util/block_util.ts";
    import { getFileURL } from "#lib/util/file_util.ts";
    import {
        unblockFromProfileTab,
        useProfileReveal,
    } from "#lib/util/profile_blocked.ts";
    import { untrack } from "svelte";
    import { _ } from "svelte-i18n";

    let { data } = $props();

    const setProfileRevealed = useProfileReveal();

    // The blocked author's lists and feed, fetched on "Show anyway". They only
    // exist while this page shows them.
    let isRevealed = $state(false);
    let revealedLists = $state<typeof data.lists | undefined>();
    const lists = $derived(revealedLists ?? data.lists);

    // A refresh must not swap the revealed feed back for the filtered one.
    $effect(() => {
        const nextFeed = data.feed;
        if (untrack(() => isRevealed)) return;
        feed = nextFeed;
    });

    let feed = $state(untrack(() => data.feed));

    // Another profile, or a block that was added or removed, starts unrevealed.
    const gateKey = $derived(`${data.profile.acct}|${!!data.block}`);
    $effect(() => {
        gateKey;
        untrack(() => {
            isRevealed = false;
            revealedLists = undefined;
            feed = data.feed;
        });
    });

    async function reveal() {
        const filter: ListFilter = {
            q: "",
            author: "",
            shared: true,
            public: true,
            sort: "created",
            sortOrder: "+",
        };
        const [nextLists, nextFeed] = await Promise.all([
            profile_lists_index(page.params.handle!, filter, 1, 6, fetch, {
                showBlocked: data.actor.id,
            }),
            profile_feed_index(page.params.handle!, 1, 10, fetch, {
                showBlocked: data.actor.id,
            }),
        ]);
        revealedLists = nextLists.items;
        feed = nextFeed;
        isRevealed = true;
        setProfileRevealed(true);
    }

    function hide() {
        isRevealed = false;
        revealedLists = undefined;
        feed = data.feed;
        setProfileRevealed(false);
    }

    // The menus on the cards report and block the profile's own actor. A remote
    // profile's timeline holds that server's ids, so its trails are loaded
    // through this server before they are reported.
    const menuAuthor = $derived({
        id: data.actor.id as string,
        acct: data.profile.acct as string,
    });

    let loading: boolean = false;

    let pagination = $derived({
        page: feed.page,
        totalPages: feed.totalItems,
    });

    async function onListScroll(e: Event) {
        if (
            window.innerHeight + window.scrollY >=
                0.8 * document.body.offsetHeight &&
            pagination.page !== pagination.totalPages &&
            !loading
        ) {
            loading = true;
            await loadNextPage();
            loading = false;
        }
    }

    async function loadNextPage() {
        pagination.page += 1;
        feed = await profile_feed_index(
            page.params.handle!,
            pagination.page,
            10,
            fetch,
            isRevealed ? { showBlocked: data.actor.id } : undefined,
        );
    }

    function handleFeedItemClick(f: FeedItem) {
        const author = f.expand.item.expand?.author;
        if (f.type == "trail") {
            goto(
                `/trail/view/@${author?.preferred_username}@${author?.domain}/${f.item}`,
            );
        } else {
            goto(
                `/lists/@${author?.preferred_username}@${author?.domain}/${f.item}`,
            );
        }
    }
</script>

<svelte:window onscroll={onListScroll} />

<svelte:head>
    <title>{$_("profile")} | wanderer</title>
</svelte:head>

{#key data.profile.acct}
<BlockedGate
    blocked={!!data.block}
    acct={data.profile.acct}
    kind="profile"
    onunblock={() => unblockFromProfileTab(data.block!, data.profile.acct)}
    onreveal={reveal}
    onhide={hide}
>
<div class="space-y-6">
    <div class="space-y-4">
        <h4 class="text-xl font-semibold">
            {$_("about")}
            {data.profile.username}
            {#if data.isOwnProfile && data.profile.bio.length}
                <a aria-label="Edit bio" class="ml-4" href="/settings/profile"
                    ><i class="fa fa-pen text-base"></i></a
                >
            {/if}
        </h4>
        {#if data.profile.bio.length}
            <div class="prose dark:prose-invert">{@html sanitizeHTML(data.profile.bio)}</div>
        {:else if data.isOwnProfile}
            <a class="btn-primary inline-block" href="/settings/profile"
                >+ {$_("add-bio")}</a
            >
        {:else}
            <p class="w-full text-center text-gray-500 text-sm">
                {$_("empty-bio", {
                    values: { username: data.profile.preferredUsername },
                })}
            </p>
        {/if}
    </div>
    <div class="space-y-4">
        <h4 class="text-xl font-semibold">
            {$_("list", { values: { n: 2 } })}
        </h4>
        <div class="flex gap-x-4 overflow-x-scroll">
            {#if !lists.length && data.isOwnProfile}
                <a class="btn-primary inline-block" href="/lists/edit/new"
                    >+ {$_("new-list")}</a
                >
            {:else if !lists.length}
                <p class="w-full text-center text-gray-500 text-sm">
                    {$_("empty-lists", {
                        values: { username: data.profile.preferredUsername },
                    })}
                </p>
            {/if}
            {#each lists as list}
                <a
                    href="/lists/{page.params.handle}/{list.id}"
                    class="relative w-64 h-48 rounded-xl overflow-hidden group shrink-0"
                >
                    <img
                        class="w-full h-full object-cover transition-transform group-hover:scale-110"
                        src={list.avatar
                            ? getFileURL(list, list.avatar, "600x0")
                            : $theme === "light"
                              ? emptyStateTrailLight
                              : emptyStateTrailDark}
                        alt="avatar"
                    />

                    <div
                        class="absolute bottom-0 w-full h-2/3 bg-gradient-to-b from-transparent to-black opacity-50"
                    ></div>
                    <h5
                        class="absolute bottom-4 left-4 font-semibold text-white"
                    >
                        {list.name}
                    </h5>
                </a>
            {/each}
        </div>
    </div>
    <div class="space-y-4">
        <h4 class="text-xl font-semibold">Timeline</h4>
        {#if !feed.items?.length && data.isOwnProfile}
            <a class="btn-primary inline-block" href="/trail/edit/new"
                >+ {$_("new-trail")}</a
            >
        {:else if !feed.items?.length}
            <p class="w-full text-center text-gray-500 text-sm">
                {$_("empty-activities", {
                    values: { username: data.profile.preferredUsername },
                })}
            </p>
        {/if}
        {#each feed.items as item}
            <div
                class="py-1 cursor-pointer"
                role="presentation"
                onclick={() => handleFeedItemClick(item)}
            >
                <FeedCard
                    feedItem={item}
                    author={menuAuthor}
                    authorBlocked={isRevealed}
                    resolveTrail={data.actor.is_local
                        ? undefined
                        : () => trails_show(item.item, data.profile.acct)}
                    onblocked={showBlockedNotice}
                    onunblock={() =>
                        unblockFromProfileTab(data.block!, data.profile.acct)}
                ></FeedCard>
            </div>
        {/each}
    </div>
</div>
</BlockedGate>
{/key}
