<script lang="ts">
    import { page } from "$app/state";
    import TrailList from "#lib/components/trail/trail_list.svelte";
    import TrailSearchBar from "#lib/components/trail/trail_search_bar.svelte";
    import type { TrailFilter } from "#lib/models/trail.ts";
    import { profile_trails_index } from "#lib/stores/profile_store.ts";
    import { loadSearchLayout, searchLayout, updateSearchLayout } from "#lib/stores/search_layout_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { buildFilterText } from "#lib/stores/trail_store.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { onMount, untrack } from "svelte";
    import { _ } from "svelte-i18n";
    import type { PageData } from "./$types";

    let { data }: { data: PageData } = $props();

    let loading = $state(true);

    let pagination = $state({
        page: untrack(() => data.trails.page),
        totalPages: untrack(() => data.trails.totalPages),
        items: 12,
    });

    let trails = $state(untrack(() => data.trails));

    let filter: TrailFilter = $state(untrack(() => data.filter));

    onMount(() => {
        loadSearchLayout();
    });

    function handleFilterUpdate() {
        return paginate(pagination.page);
    }

    function applySearch(next: TrailFilter) {
        filter = next;
        void paginate(1);
    }

    async function paginate(newPage: number, items: number = pagination.items) {
        loading = true;
        try {
            const filterText = buildFilterText($currentUser, filter, true);
            const response = await profile_trails_index(
                page.params.handle!,
                filter,
                newPage,
                items,
                fetch,
                filterText,
            );
            trails = response;
            pagination.page = response.page;
            pagination.totalPages = response.totalPages;
            pagination.items = items;
        } catch (e) {
            show_toast({
                icon: "close",
                text: "Error loading trails.",
                type: "error",
            });
        } finally {
            loading = false;
        }
    }
</script>

<svelte:head>
    <title>{$_("profile")} | wanderer</title>
</svelte:head>
<div class="profile-trails">
    <TrailList
        bind:pagination
        {loading}
        fullWidthCards={true}
        bind:trails={trails.items}
        views={["cards", "list"]}
        compactControls
        inlineControls
        bind:filter
        onupdate={handleFilterUpdate}
        onpagination={paginate}
        searchPosition="top"
        searchExpansion={$searchLayout.expansion}
        onsearchexpansion={expansion => updateSearchLayout({ expansion })}
    >
        {#snippet searchBar()}
            <TrailSearchBar
                categories={data.categories ?? []}
                subcategories={data.subcategories ?? []}
                bind:filter
                defaults={data.filter}
                showAuthor={false}
                inlineControls
                layout={$searchLayout.expansion}
                filterSections={page.data.settings?.behavior?.searchFilterSections}
                onapply={applySearch}
            />
        {/snippet}
    </TrailList>
</div>

<style>
    .profile-trails {
        --trail-controls-inset: .6rem;
        --trail-controls-top: .3125rem;
        min-width: 0;
    }

    @media (max-width: 639px) {
        .profile-trails {
            --trail-controls-inset: .4rem;
        }
    }
</style>
