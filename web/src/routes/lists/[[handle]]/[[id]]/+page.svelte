<script lang="ts">
    import { goto } from "$app/navigation";
    import { page } from "$app/state";
    import type { DropdownItem } from "#lib/components/base/dropdown.svelte";
    import SkeletonCard from "#lib/components/base/skeleton_card.svelte";
    import BlockedGate from "#lib/components/blocked_gate.svelte";
    import ConfirmModal from "#lib/components/confirm_modal.svelte";
    import EmptyStateSearch from "#lib/components/empty_states/empty_state_search.svelte";
    import ListCard from "#lib/components/list/list_card.svelte";
    import ListSearchBar from "#lib/components/list/list_search_bar.svelte";
    import ListPanel from "#lib/components/list/list_panel.svelte";
    import ListShareModal from "#lib/components/list/list_share_modal.svelte";
    import MapWithElevationMaplibre from "#lib/components/trail/map_with_elevation_maplibre.svelte";
    import TrailInfoPanel from "#lib/components/trail/trail_info_panel.svelte";
    import type { Block, ViewerBlock } from "#lib/models/block.ts";
    import { List, type ListFilter } from "#lib/models/list.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import {
        lists_delete,
        lists_search_filter,
        lists_show,
    } from "#lib/stores/list_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { trails_show } from "#lib/stores/trail_store.ts";
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
    import { announceBlocked, focusUnblockedRecord, unblockUser } from "#lib/util/block_util.ts";
    import { listBlockOutcome } from "#lib/util/list_block.ts";
    import * as M from "maplibre-gl";

    import { onMount, tick, untrack } from "svelte";
    import { _ } from "svelte-i18n";

    let { data } = $props();

    const pagination: { page: number; totalPages: number } = $state({
        page: 1,
        totalPages: untrack(() => data.lists.totalPages),
    });

    let lists: List[] = $state(untrack(() => data.lists.items));

    let confirmModal: ConfirmModal | undefined = $state();
    let listShareModal: ListShareModal | undefined = $state();

    let filter: ListFilter = $state(page.data.filter);

    let listsFullWidth = $state(true);
    let resultsElement: HTMLDivElement | undefined = $state();
    let map: M.Map | undefined = $state();
    let mapWithElevation: MapWithElevationMaplibre | undefined = $state();
    let markers: M.Marker[] = $state([]);

    let selectedList: List | null = $state(
        untrack(() =>
            page.params.handle && page.params.id ? data.lists.items[0] : null,
        ),
    );
    let selectedTrail: Trail | null = $state(null);

    // A direct link to a record whose author the viewer blocked shows a notice
    // instead of the page. The revealed list lives only here and is tied to the
    // record it was fetched for, so it cannot outlive a navigation or an unblock.
    const directLink = $derived(!!(page.params.handle && page.params.id));
    const pageList = $derived(data.lists.items[0]);

    // A block made on this page stands in for the one the page data does not
    // have yet. Reloading would not show the notice: a list that was only
    // shared with the viewer is gone once its author is blocked.
    let madeHere: { listId: string | undefined; block: ViewerBlock } | undefined = $state();
    const activeBlock = $derived(
        data.block ??
            (directLink && madeHere && madeHere.listId === pageList?.id
                ? madeHere.block
                : undefined),
    );
    $effect.pre(() => {
        if (
            madeHere &&
            (data.block || !directLink || madeHere.listId !== pageList?.id)
        ) {
            madeHere = undefined;
        }
    });

    const blocked = $derived(directLink && !!activeBlock);
    // The list the page data names is the one the notice and its actions belong to.
    const atOwnAddress = $derived(
        directLink && !!selectedList && selectedList.id === pageList?.id,
    );
    const gateKey = $derived(
        blocked ? `${page.params.handle}/${page.params.id}` : "",
    );
    let reveal: { key: string; list: List } | undefined = $state();
    const revealedList = $derived(
        blocked && reveal?.key === gateKey ? reveal.list : undefined,
    );

    // Trails by the blocked author inside a revealed list are fetched with the
    // reveal as well; trails by anyone else are fetched normally.
    function trailRevealed(trail: Trail) {
        return !!revealedList && !!trail.viewer_block;
    }

    async function revealList() {
        const key = gateKey;
        const list = await lists_show(
            page.params.id!,
            page.params.handle,
            fetch,
            { showBlocked: pageList.author },
        );
        reveal = { key, list };
        selectedList = list;
        selectedTrail = null;
    }

    function hideList() {
        reveal = undefined;
        selectedList = data.lists.items[0] ?? null;
        selectedTrail = null;
    }

    async function unblockPageAuthor() {
        try {
            await unblockUser(activeBlock!, page.params.handle!);
        } catch {
            show_toast({
                type: "error",
                icon: "close",
                text: $_("error-unblocking-user"),
            });
            return;
        }
        madeHere = undefined;
        await focusUnblockedRecord();
    }

    // After an unblock the page data is the unfiltered record again.
    let wasBlocked = untrack(() => blocked);
    $effect(() => {
        const isBlocked = blocked;
        if (isBlocked === wasBlocked) return;
        wasBlocked = isBlocked;
        untrack(() => {
            reveal = undefined;
            if (directLink) {
                selectedList = data.lists.items[0] ?? null;
                selectedTrail = null;
            } else if (!isBlocked) {
                // The route left the blocked list for the overview, which the page
                // data holds; the blocked list must not stay selected or listed.
                selectedList = null;
                selectedTrail = null;
                lists = data.lists.items;
                pagination.page = data.lists.page;
                pagination.totalPages = data.lists.totalPages;
                loadAllListsOnNextBack = false;
            }
        });
    });

    let loading: boolean = $state(true);
    let loadingNextPage: boolean = $state(false);
    let refreshing = $state(false);
    let searchRevision = 0;
    let searchController: AbortController | undefined;

    let loadAllListsOnNextBack = false;

    let selectedTrailIndex = $derived(selectedTrail ? 0 : null);

    let selectedTrailWaypoints = $derived(
        (selectedTrail as Trail | null)?.expand?.waypoints_via_trail,
    );

    onMount(() => {
        listsFullWidth = localStorage.getItem("listsFullWidth") !== "false";
        void tick().then(() => map?.resize());
        if (page.params.handle && page.params.id) {
            // setCurrentList(data.lists[0]);
            // only the requested list has been loaded at this point
            // load all lists the next time the user presses the back button
            loadAllListsOnNextBack = true;
        }
        loading = false;
        return () => {
            ++searchRevision;
            searchController?.abort();
        };
    });

    // The results element is not mounted while the blocked notice is shown, so
    // the layout observers follow it instead of the page mount.
    $effect(() => {
        const results = resultsElement;
        if (!results) return;
        resizeLayout();
        const searchSize = new ResizeObserver(resizeLayout);
        const search = results.closest("main")?.querySelector("[data-search-root]");
        if (search) searchSize.observe(search);
        window.addEventListener("resize", resizeLayout);
        window.visualViewport?.addEventListener("resize", resizeLayout);
        return () => {
            searchSize.disconnect();
            window.removeEventListener("resize", resizeLayout);
            window.visualViewport?.removeEventListener("resize", resizeLayout);
        };
    });

    async function toggleWidth() {
        listsFullWidth = !listsFullWidth;
        localStorage.setItem("listsFullWidth", String(listsFullWidth));
        await tick();
        resizeLayout();
        map?.resize();
    }

    function resizeLayout() {
        if (!resultsElement) return;
        if (!window.matchMedia("(width >= 768px)").matches) {
            resultsElement.style.height = "";
            return;
        }
        const viewport = window.visualViewport;
        const bottom = (viewport?.offsetTop ?? 0) + (viewport?.height ?? window.innerHeight);
        const lockedScroll = document.body.style.position === "fixed" ? -parseFloat(document.body.style.top || "0") : window.scrollY;
        resultsElement.style.height = `${Math.max(280, bottom - (resultsElement.getBoundingClientRect().top + lockedScroll) - 12)}px`;
    }

    async function handleDropdownClick(item: DropdownItem) {
        if (!selectedList) {
            return;
        }
        if (item.value == "share") {
            listShareModal?.openModal();
        } else if (item.value == "edit") {
            goto("/lists/edit/" + selectedList.id);
        } else if (item.value == "delete") {
            confirmModal?.openModal();
        }
    }

    async function deleteList() {
        if (!selectedList) {
            return;
        }
        await lists_delete(selectedList);
        await updateFilter();
        selectedList = null;
    }

    async function setCurrentList(item: List) {
        const fullList = await lists_show(
            item.id!,
            handleFromRecordWithIRI(item),
            fetch,
        );
        selectedList = fullList;
        document.getElementById("list-container")?.scrollTo({ top: 0 });
    }

    function acctOf(record: List | Trail): string {
        try {
            return handleFromRecordWithIRI(record);
        } catch {
            return "";
        }
    }

    function focusBlockedNotice() {
        document.querySelector<HTMLElement>("[data-blocked-notice] h2")?.focus();
    }

    async function leaveList(list: List) {
        selectedList = null;
        selectedTrail = null;
        map?.flyTo({ animate: true, zoom: 1, center: [0, 0] });
        announceBlocked(acctOf(list));
        await tick();
        // A card is no control; it only becomes focusable when a list was left.
        const card = document.querySelector<HTMLElement>(".list-list-item");
        card?.setAttribute("tabindex", "-1");
        (card ?? document.querySelector<HTMLElement>("main"))?.focus();
        loadAllListsOnNextBack = false;
        await updateFilter(false);
    }

    // Everything after the author of the open list was blocked, from the list's
    // own menu or from the menu of a trail inside it.
    async function handleListAuthorBlocked(
        block: Block,
        list: List,
        outcome: "notice" | "open-address" | "leave-list" | "stay",
    ) {
        loadAllListsOnNextBack = true;
        lists = lists.filter((l) => l.author !== block.blocked);
        if (outcome === "notice") {
            madeHere = { listId: list.id, block: { id: block.id!, created: block.created ?? "" } };
            await tick();
            focusBlockedNotice();
        } else if (outcome === "open-address") {
            await goto(`/lists/${acctOf(list)}/${list.id}`, { reset: false });
            await tick();
            focusBlockedNotice();
        } else if (outcome === "leave-list") {
            await leaveList(list);
        } else {
            announceBlocked(acctOf(list));
        }
    }

    async function handleListBlocked(block: Block) {
        const list = selectedList;
        if (!list) return;
        const outcome = listBlockOutcome({
            blockedId: block.blocked,
            listAuthor: list.author,
            listPublic: list.public,
            atOwnAddress,
        });
        await handleListAuthorBlocked(
            block,
            list,
            outcome === "leave-trail" ? "stay" : outcome,
        );
    }

    function withoutTrailsOf(list: List, actorId: string): List {
        return {
            ...list,
            expand: {
                ...list.expand,
                trails: list.expand?.trails?.filter((t) => t.author !== actorId),
            },
        };
    }

    // The list fetched again after a block, or the loaded one without the
    // blocked person's trails when the request fails.
    async function reloadList(list: List, actorId: string): Promise<List> {
        try {
            return await lists_show(list.id!, acctOf(list), fetch, {
                showBlocked: revealedList?.id === list.id ? list.author : undefined,
            });
        } catch {
            return withoutTrailsOf(list, actorId);
        }
    }

    // Replaces the selected list without any loading state, also while a trail
    // is open in front of it.
    async function refreshList(list: List, actorId: string) {
        const fresh = await reloadList(list, actorId);
        if (selectedList?.id === list.id) selectedList = fresh;
    }

    // Fetching a long list takes a while, because it loads the GPX of every
    // trail, so the blocked person's trails leave the screen before that.
    async function leaveTrail(block: Block, list: List, trail: Trail) {
        selectedList = withoutTrailsOf(list, block.blocked);
        selectedTrail = null;
        announceBlocked(acctOf(trail));
        await focusUnblockedRecord();
        void refreshList(list, block.blocked);
    }

    // Answers true when the page took care of the block, so the trail panel
    // leaves its thread alone.
    async function handleTrailBlocked(block: Block): Promise<boolean> {
        const list = selectedList;
        const trail = selectedTrail;
        if (!list || !trail) return false;
        const outcome = listBlockOutcome({
            blockedId: block.blocked,
            listAuthor: list.author,
            listPublic: list.public,
            atOwnAddress,
            trailAuthor: trail.author,
        });
        if (outcome === "stay" || outcome === "leave-trail") {
            loadAllListsOnNextBack = true;
            lists = lists.filter((l) => l.author !== block.blocked);
            if (outcome === "stay") {
                void refreshList(list, block.blocked);
                return false;
            }
            await leaveTrail(block, list, trail);
            return true;
        }
        await handleListAuthorBlocked(block, list, outcome);
        return true;
    }

    async function back() {
        if (selectedTrail) {
            selectedTrail = null;
        } else if (selectedList) {
            selectedList = null;
            map?.flyTo({
                animate: true,
                zoom: 1,
                center: [0, 0],
            });
        }
        if (loadAllListsOnNextBack) {
            await updateFilter(false);
            loadAllListsOnNextBack = false;
        }
    }

    async function selectTrail(trail: Trail) {
        const fullTrail = await trails_show(
            trail.iri ? trail.iri.substring(trail.iri.length - 15) : trail.id!,
            handleFromRecordWithIRI(trail),
            undefined,
            "track",
            fetch,
            { showBlocked: trailRevealed(trail) ? trail.author : undefined },
        );
        selectedTrail = fullTrail;

        mapWithElevation?.unHighlightTrail(trail.id!);
        window.scrollTo({ top: 0 });
    }

    function highlightTrail(trail: Trail) {
        mapWithElevation?.highlightTrail(trail.id!);
    }

    function unHighlightTrail(trail: Trail) {
        mapWithElevation?.unHighlightTrail(trail.id!);
    }

    async function onListScroll(e: Event) {
        if (refreshing) return;
        const container = e.target as HTMLDivElement;
        const scrollTop = container.scrollTop;
        const scrollHeight = container.scrollHeight;
        const clientHeight = container.clientHeight;

        if (
            scrollTop + clientHeight >= scrollHeight * 0.8 &&
            pagination.page !== pagination.totalPages &&
            !loadingNextPage
        ) {
            loadingNextPage = true;
            await loadNextPage();
            loadingNextPage = false;
        }
    }

    async function loadNextPage() {
        const revision = searchRevision;
        const response = await lists_search_filter({ ...filter }, pagination.page + 1);
        if (revision !== searchRevision) return;
        lists = response.items;
        pagination.page = response.page;
        pagination.totalPages = response.totalPages;
    }

    async function updateFilter(resetMap: boolean = true) {
        const revision = ++searchRevision;
        searchController?.abort();
        const controller = new AbortController();
        searchController = controller;
        const fetcher: typeof fetch = (url, options) => fetch(url, { ...options, signal: controller.signal });
        loading = lists.length === 0;
        refreshing = true;

        if ((selectedList || selectedTrail) && resetMap) {
            selectedList = null;
            selectedTrail = null;
            map?.flyTo({
                animate: true,
                zoom: 1,
                center: [0, 0],
            });
        }

        pagination.page = 1;
        try {
            const response = await lists_search_filter({ ...filter }, 1, 30, fetcher);
            if (revision !== searchRevision) return;
            lists = response.items;
            pagination.page = response.page;
            pagination.totalPages = response.totalPages;
        } catch (error) {
            if (!controller.signal.aborted) throw error;
        } finally {
            if (revision === searchRevision) { loading = false; refreshing = false; }
        }
    }
</script>

<svelte:head>
    <title>{$_("list", { values: { n: 2 } })} | wanderer</title>
</svelte:head>
<main tabindex="-1" class="lists-layout grid grid-cols-1 items-start gap-3 max-w-7xl" class:full-width={listsFullWidth}>
    <ListSearchBar bind:filter wide={listsFullWidth} onwidthtoggle={toggleWidth} onapply={() => updateFilter()} />
    {#key gateKey}
    <div
        class={blocked ? (revealedList ? "mx-4 mt-4" : "mx-4 mt-16") : "contents"}
    >
    <BlockedGate
        {blocked}
        acct={page.params.handle ?? ""}
        kind="list"
        onunblock={unblockPageAuthor}
        onreveal={revealList}
        onhide={hideList}
    >
    <div class="list-results" aria-busy={!selectedList && !selectedTrail && (loading || refreshing)} bind:this={resultsElement}>
        <div class="list-list order-1 md:order-none" class:selected-list={Boolean(selectedList)}>
            <div
                id="list-container"
                class="overflow-y-auto overflow-x-clip"
                onscroll={onListScroll}
            >
                {#if !selectedList}
                    <div class="list-card-results">
                        {#if loading}
                            {#each { length: 3 } as _, index}
                                <SkeletonCard></SkeletonCard>
                            {/each}
                        {:else if lists.length == 0}
                            <EmptyStateSearch width={356}></EmptyStateSearch>
                        {:else}
                            {#each lists as item, i}
                                <div
                                    class="list-list-item"
                                    onclick={() => setCurrentList(item)}
                                    role="presentation"
                                >
                                    <ListCard list={item}></ListCard>
                                </div>
                            {/each}
                        {/if}
                    </div>
                {:else if selectedList && !selectedTrail}
                    <ListPanel
                        list={selectedList}
                        onback={back}
                        onmouseenter={(data) => highlightTrail(data.trail)}
                        onmouseleave={(data) => unHighlightTrail(data.trail)}
                        onchange={(item) => handleDropdownClick(item)}
                        onclick={(data) => selectTrail(data.trail)}
                        onblocked={handleListBlocked}
                        onunblock={revealedList ? unblockPageAuthor : undefined}
                    ></ListPanel>
                {:else if selectedList && selectedTrail}
                    <TrailInfoPanel
                        initTrail={selectedTrail}
                        showBlocked={trailRevealed(selectedTrail) ? selectedTrail.author : undefined}
                        mode="list"
                        onback={back}
                        onblocked={handleTrailBlocked}
                        onunblock={trailRevealed(selectedTrail) ? unblockPageAuthor : undefined}
                        {markers}
                        handle={handleFromRecordWithIRI(selectedTrail)}
                        ontrailupdate={(updated) => {
                            if (selectedTrail && updated.id === selectedTrail.id) {
                                selectedTrail = updated;
                            }
                        }}
                    ></TrailInfoPanel>
                {/if}
            </div>
        </div>
        <div id="trail-map">
            <MapWithElevationMaplibre
                trails={selectedTrail
                    ? [selectedTrail]
                    : (selectedList?.expand?.trails ?? [])}
                waypoints={selectedTrailWaypoints}
                bind:map
                bind:this={mapWithElevation}
                bind:markers
                activeTrail={selectedTrailIndex}
                fitBounds="animate"
                onselect={(trail) => {
                    selectedTrail = trail;
                }}
                showInfoPopup={true}
                showTerrain={true}
            ></MapWithElevationMaplibre>
        </div>
    </div>

    <ConfirmModal
        text={$_("delete-list-confirm")}
        bind:this={confirmModal}
        onconfirm={deleteList}
    ></ConfirmModal>
    {#if selectedList}
        <ListShareModal bind:this={listShareModal} list={selectedList}
        ></ListShareModal>
    {/if}
    </BlockedGate>
    </div>
    {/key}
</main>

<style>
    .lists-layout { grid-template-columns: minmax(0, 1fr); margin-inline: auto; min-width: 0; width: calc(100% - 3rem); }
    .lists-layout.full-width { max-width: none; }
    .list-results[aria-busy="true"] .list-card-results { opacity: .55; }
    .list-results { display: grid; gap: 1rem; grid-template-columns: minmax(0, 1fr); margin-top: .25rem; min-width: 0; }
    .list-list { display: flex; flex-direction: column; min-height: 0; min-width: 0; }
    .selected-list { border: 1px solid rgba(var(--input-border)); border-radius: .9rem; overflow: hidden; }
    #list-container { flex: 1; min-height: 0; }
    .list-card-results { display: flex; flex-direction: column; gap: 1rem; padding-right: .25rem; }
    .list-list-item { border: 1px solid rgba(var(--input-border)); border-radius: 1rem; overflow: hidden; }
    #trail-map { border: 1px solid rgba(var(--input-border)); border-radius: .9rem; height: 20rem; min-height: 0; min-width: 0; overflow: hidden; }
    @media (width >= 768px) {
        .list-results { grid-template-columns: clamp(360px, 32vw, 440px) minmax(0, 1fr); height: calc(100dvh - 225px); min-height: 280px; }
        #trail-map { height: 100%; }
    }
    @media (max-width: 639px) {
        .lists-layout { width: calc(100% - 1.5rem); }
    }
</style>
