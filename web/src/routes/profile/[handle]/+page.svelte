<script lang="ts">
    import { page } from "$app/state";
    import FeedTimeline from "#lib/components/home/feed_timeline.svelte";
    import { FeedPager } from "#lib/stores/feed_pager.svelte.ts";
    import { profile_feed_index } from "#lib/stores/profile_store.ts";
    import { onMount } from "svelte";
    import { _ } from "svelte-i18n";

    let { data } = $props();

    const PER_PAGE = 10;

    function profilePager(handle: string, first: typeof data.feed) {
        let next = first ? first.page + 1 : 1;
        return new FeedPager(
            async () => {
                const result = await profile_feed_index(handle, next, PER_PAGE);
                next = result.page + 1;
                return { items: result.items, done: result.page >= result.totalPages };
            },
            first ? { items: first.items, done: first.page >= first.totalPages } : undefined,
        );
    }

    // Another profile reuses this page, so the pager follows the handle.
    let pager = $derived(profilePager(page.params.handle!, data.feed));

    // Days are grouped in UTC until hydration, so that server and browser agree.
    let mounted = $state(false);
    onMount(() => {
        mounted = true;
    });

    let username = $derived(data.profile.preferredUsername);
</script>

<FeedTimeline
    {pager}
    utc={!mounted}
    ontraildelete={(id) => pager.removeTrail(id)}
    ontrailupdate={(trail) => pager.updateTrail(trail, !data.isOwnProfile)}
>
    {#snippet empty()}
        {#if data.isOwnProfile}
            <div class="profile-empty">
                <p>{$_("empty-activities", { values: { username } })}</p>
                <a class="feed-btn primary" href="/trail/edit/new" data-sveltekit-reload>{$_("new-trail")}</a>
            </div>
        {:else}
            <p class="side-note">{$_("empty-activities", { values: { username } })}</p>
        {/if}
    {/snippet}
</FeedTimeline>

<style>
    .profile-empty {
        display: flex;
        flex-wrap: wrap;
        align-items: center;
        justify-content: space-between;
        gap: 1rem;
        padding: 1.25rem 1.5rem;
        border: 1px dashed var(--home-line);
        border-radius: 0.5rem;
        color: var(--home-fog);
    }
</style>
