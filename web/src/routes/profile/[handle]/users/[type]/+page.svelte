<script lang="ts">
    import { page } from "$app/state";
    import BlockedGate from "#lib/components/blocked_gate.svelte";
    import { unblockFromProfileTab } from "#lib/util/profile_blocked.ts";
    import { profile_follows_index } from "#lib/stores/profile_store.ts";
    import { loadFollowsPages } from "#lib/util/follows_paging.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { APIError } from "#lib/util/api_util.ts";
    import { untrack } from "svelte";
    import { _ } from "svelte-i18n";
    let { data } = $props();

    let follows = $state(untrack(() => data.follows));

    $effect(() => {
        page.params.type;
        follows = data.follows;
        // Blocked actors are left out of a page, which can leave the first one
        // empty while the list goes on.
        if (data.follows.items.length === 0 && hasMore(data.follows)) {
            untrack(() => loadMore());
        }
    });

    let loading: boolean = $state(false);

    // `next` decides when the backend sends it, older backends only send totalPages
    function hasMore(list: typeof follows): boolean {
        if ("next" in list) {
            return !!list.next;
        }
        return list.page < list.totalPages;
    }

    async function onListScroll(e: Event) {
        if (
            window.innerHeight + window.scrollY >=
                0.8 * document.body.offsetHeight &&
            hasMore(follows)
        ) {
            await loadMore();
        }
    }

    async function loadMore() {
        if (loading) return;
        loading = true;
        try {
            await loadNextPage();
        } finally {
            loading = false;
        }
    }

    async function loadNextPage() {
        // Navigating to another list replaces `follows`; a response for the
        // old one must not overwrite it or its cursor
        const list = follows;
        try {
            const extended = await loadFollowsPages(
                list,
                (current) =>
                    profile_follows_index(
                        page.params.handle!,
                        page.params.type as "followers" | "following",
                        current.page + 1,
                        fetch,
                        current.next || undefined,
                    ),
                hasMore,
                () => follows === list,
            );
            if (extended) {
                follows = extended;
            }
        } catch (e) {
            if (follows !== list) {
                return;
            }
            if (e instanceof APIError) {
                show_toast({
                    icon: "close",
                    text: `${e.status}: ${e.message}`,
                    type: "error",
                });
            }
        }
    }
</script>

<svelte:window onscroll={onListScroll} />

{#key data.profile.acct}
<BlockedGate
    blocked={!!data.block}
    acct={data.profile.acct}
    kind="profile"
    onunblock={() => unblockFromProfileTab(data.block!, data.profile.acct)}
>
<div style="min-height: 70vh">
    <h1 class="text-3xl font-semibold mb-4">{$_(page.params.type!)}</h1>
    <ul class="space-y-4">
        {#each follows.items as follow}
            <a
                href="/profile/@{follow.preferred_username}{follow.is_local
                    ? ''
                    : '@' + follow.domain}"
            >
                <li
                    class="flex items-center gap-x-4 hover:bg-menu-item-background-hover p-2"
                >
                    <img
                        class="rounded-full w-10 aspect-square overflow-hidden"
                        src={follow.icon ||
                            `https://api.dicebear.com/7.x/initials/svg?seed=${follow.preferred_username}&backgroundType=gradientLinear`}
                        alt="avatar"
                    />
                    <div>
                        <p class="text-lg font-medium">
                            {follow.username}
                        </p>
                        <p class="text-sm text-gray-500 break-all">
                            @{follow.preferred_username}@{follow.domain}
                        </p>
                    </div>
                </li>
            </a>
        {/each}
    </ul>
    {#if loading}
        <div class="flex items-center justify-center mt-6">
            <div class="aspect-square spinner"></div>
        </div>
    {/if}
</div>
</BlockedGate>
{/key}
