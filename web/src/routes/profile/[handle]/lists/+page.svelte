<script lang="ts">
    import { page } from "$app/state";
    import LoadMoreButton from "#lib/components/base/load_more_button.svelte";
    import ListCard from "#lib/components/list/list_card.svelte";
    import type { List } from "#lib/models/list.ts";
    import { profile_lists_index } from "#lib/stores/profile_store.ts";
    import { _ } from "svelte-i18n";

    let { data } = $props();

    // Reset by a new load: another profile, or the root layout's refresh after
    // signing in or out, which can also happen in another tab.
    let lists: List[] = $derived(data.lists?.items ?? []);
    let pageNumber = $derived(data.lists?.page ?? 0);
    let totalPages = $derived(data.lists?.totalPages ?? 0);
    let failed = $derived(data.lists === null);
    let loading = $state(false);

    async function loadMore() {
        // A page requested before a new load must not be added to its lists.
        const current = lists;
        loading = true;
        failed = false;
        try {
            const next = await profile_lists_index(page.params.handle!, data.filter, pageNumber + 1, data.perPage);
            if (lists !== current) {
                return;
            }
            lists = [...current, ...next.items];
            pageNumber = next.page;
            totalPages = next.totalPages;
        } catch (e) {
            console.error(e);
            if (lists === current) {
                failed = true;
            }
        } finally {
            loading = false;
        }
    }
</script>

<svelte:head>
    <title>{$_("profile")} | wanderer</title>
</svelte:head>

{#if lists.length > 0}
    <ul class="profile-lists">
        {#each lists as list (list.id)}
            <li>
                <a href="/lists/{page.params.handle}/{list.id}"><ListCard {list}></ListCard></a>
            </li>
        {/each}
    </ul>
{:else if !failed && !loading}
    <p class="profile-lists-empty">
        {$_("empty-lists", { values: { username: page.data.profile.preferredUsername } })}
    </p>
{/if}

{#if failed || loading || pageNumber < totalPages}
    <div class="profile-lists-more">
        <LoadMoreButton
            {loading}
            {failed}
            loadingLabel="{$_('loading')}…"
            error={$_("profile-lists-load-failed")}
            onclick={loadMore}
        />
    </div>
{/if}

<style>
    .profile-lists {
        display: grid;
        grid-template-columns: minmax(0, 1fr);
        gap: 1rem 2rem;
    }

    .profile-lists a {
        display: block;
        height: 100%;
        color: inherit;
        border: 1px solid var(--home-line);
        border-radius: 0.75rem;
    }

    .profile-lists a > :global(div) {
        height: 100%;
        border-radius: calc(0.75rem - 1px);
    }

    .profile-lists a:focus-visible {
        outline: 2px solid var(--home-text);
        outline-offset: 2px;
    }

    .profile-lists-empty {
        color: var(--home-fog);
        font-size: 0.875rem;
    }

    .profile-lists-more {
        padding: 1.5rem 0;
    }

    @media (min-width: 768px) {
        .profile-lists {
            grid-template-columns: repeat(2, minmax(0, 1fr));
        }
    }
</style>
