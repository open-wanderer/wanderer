<script lang="ts">
    import { goto } from "$app/navigation";
    import { page } from "$app/state";
    import type { DropdownItem } from "#lib/components/base/dropdown.svelte";
    import SkeletonCard from "#lib/components/base/skeleton_card.svelte";
    import LoadMoreButton from "#lib/components/base/load_more_button.svelte";
    import Modal from "#lib/components/base/modal.svelte";
    import { hitLists, overviewData, watchOverview } from "#lib/components/list/list_map.ts";
    import { MAP_MAX_POLYLINES } from "#lib/config/map.ts";
    import type { ListMapPreview } from "#lib/models/list_map.ts";
    import { bbox } from "#lib/util/geojson_util.ts";
    import ConfirmModal from "#lib/components/confirm_modal.svelte";
    import EmptyStateSearch from "#lib/components/empty_states/empty_state_search.svelte";
    import ListCard from "#lib/components/list/list_card.svelte";
    import ListSearchBar from "#lib/components/list/list_search_bar.svelte";
    import ListPanel from "#lib/components/list/list_panel.svelte";
    import ListShareModal from "#lib/components/list/list_share_modal.svelte";
    import MapWithElevationMaplibre from "#lib/components/trail/map_with_elevation_maplibre.svelte";
    import TrailInfoPanel from "#lib/components/trail/trail_info_panel.svelte";
    import { List, type ListFilter } from "#lib/models/list.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import {
        lists_delete,
        lists_map_preview,
        lists_search_filter,
        lists_show,
    } from "#lib/stores/list_store.ts";
    import { trails_show } from "#lib/stores/trail_store.ts";
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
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
    let resultsElement: HTMLDivElement;
    let map: M.Map | undefined = $state();
    let mapWithElevation: MapWithElevationMaplibre | undefined = $state();
    let markers: M.Marker[] = $state([]);

    let selectedList: List | null = $state(
        untrack(() =>
            page.params.handle && page.params.id ? data.lists.items[0] : null,
        ),
    );
    let selectedTrail: Trail | null = $state(null);

    let loading: boolean = $state(true);
    let loadingNextPage: boolean = $state(false);
    let nextPageFailed = $state(false);
    let refreshing = $state(false);
    let searchRevision = 0;
    const pageSize = 30;
    let searchController = new AbortController();
    let previewQueue = Promise.resolve();
    type PreviewPage = ListMapPreview & { failed?: boolean };
    let previews = $state.raw<PreviewPage[]>([]);
    let selectionFailed = $state(false);
    let trailRequest: AbortController | undefined;
    let trailFailed = $state(false);
    let mapStatus = $derived.by(() => {
        if (trailFailed) return "list-trail-open-error";
        if (selectedList) return;
        if (selectionFailed) return "list-open-error";
        if (previews.some(page => page.failed)) return "list-preview-error";
        if (overview.omittedLists) return "list-preview-omitted";
    });
    let opening = false;
    let overview = $derived(overviewData(previews, MAP_MAX_POLYLINES, lists.map(item => item.id!)));
    let choices = $state<List[]>([]);
    let chooser: Modal;
    let overviewMap = $state<M.Map>();
    let needsFit = true;
    let camera: M.JumpToOptions | undefined;
    let scrollTop = 0;
    let windowScroll = 0;

    function loadPreview(items: { id?: string }[], index: number) {
        const ids = items.flatMap(item => item.id ? [item.id] : []);
        if (!ids.length) return;
        const { signal } = searchController;
        previewQueue = previewQueue.then(async () => {
            if (signal.aborted) return;
            let result: PreviewPage;
            try {
                result = await lists_map_preview(ids, signal);
            } catch {
                if (signal.aborted) return;
                const previous = previews[index] ?? { trails: [], omittedLists: false };
                result = { ...previous, failed: true };
            }
            if (signal.aborted) return;
            const next = previews.slice();
            next.splice(index, 1, result);
            previews = next;
        });
    }

    $effect(() => {
        const target = overviewMap;
        if (!target) return;
        const data = selectedList ? { type: "FeatureCollection" as const, features: [] } : overview.data;
        const stopWatching = watchOverview(target, data);
        const movement = target.on("movestart", e => {
            if (!selectedList && (e.originalEvent || ("geolocateSource" in e && e.geolocateSource))) {
                needsFit = false;
            }
        });
        if (needsFit && data.features.length) {
            needsFit = false;
            target.fitBounds(bbox(data) as [number, number, number, number], { padding: 36, maxZoom: 14, animate: false });
        }
        return () => {
            stopWatching();
            movement.unsubscribe();
        };
    });

    function selectFromMap(event: M.MapMouseEvent) {
        if (selectedList || opening) return;
        const ids = hitLists(event, overview.trails);
        const matches = lists.filter(item => ids.has(item.id!));
        if (matches.length === 1) void setCurrentList(matches[0]);
        if (matches.length > 1) {
            choices = matches;
            chooser.openModal();
        }
    }

    let loadAllListsOnNextBack = false;

    let selectedTrailIndex = $derived(selectedTrail ? 0 : null);

    let selectedTrailWaypoints = $derived(
        (selectedTrail as Trail | null)?.expand?.waypoints_via_trail,
    );

    onMount(() => {
        listsFullWidth = localStorage.getItem("listsFullWidth") !== "false";
        void tick().then(() => map?.resize());
        if (page.params.handle && page.params.id) {
            // only the requested list has been loaded at this point
            // load all lists the next time the user presses the back button
            loadAllListsOnNextBack = true;
        } else {
            loadPreview(lists, 0);
        }
        loading = false;
        resizeLayout();
        const searchSize = new ResizeObserver(resizeLayout);
        const search = resultsElement.closest("main")?.querySelector("[data-search-root]");
        if (search) searchSize.observe(search);
        window.addEventListener("resize", resizeLayout);
        window.visualViewport?.addEventListener("resize", resizeLayout);
        return () => {
            ++searchRevision;
            trailRequest?.abort();
            searchController.abort();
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
        if (opening || refreshing) return;
        opening = true;
        selectionFailed = false;
        const revision = searchRevision;
        try {
            const { signal } = searchController;
            const fullList = await lists_show(item.id!, handleFromRecordWithIRI(item), fetch, signal);
            if (revision !== searchRevision) return;
            const container = document.getElementById("list-container");
            scrollTop = container?.scrollTop ?? 0;
            windowScroll = window.scrollY;
            if (overviewMap && !needsFit) {
                camera = { center: overviewMap.getCenter(), zoom: overviewMap.getZoom(),
                    bearing: overviewMap.getBearing(), pitch: overviewMap.getPitch() };
            }
            selectedList = fullList;
            container?.scrollTo({ top: 0 });
            await tick();
            if (selectedList && window.matchMedia("(width < 768px)").matches) {
                resultsElement.scrollIntoView({ block: "start" });
            }
        } catch {
            if (revision === searchRevision) selectionFailed = true;
        } finally {
            opening = false;
        }
    }

    async function back() {
        cancelTrailRequest();
        if (selectedTrail) {
            selectedTrail = null;
        } else if (selectedList) {
            const index = lists.findIndex(item => item.id === selectedList?.id);
            selectedList = null;
            await tick();
            if (camera) map?.jumpTo(camera);
            document.getElementById("list-container")?.scrollTo({ top: scrollTop });
            if (!loadAllListsOnNextBack) window.scrollTo({ top: windowScroll });
            if (!loadAllListsOnNextBack && index >= 0 && lists[index].iri) {
                // Opening a remote list may have populated its local relations.
                const pageIndex = Math.floor(index / pageSize);
                loadPreview(lists.slice(pageIndex * pageSize, (pageIndex + 1) * pageSize), pageIndex);
            }
        } else {
            return;
        }
        if (!selectedList && loadAllListsOnNextBack) {
            await updateFilter(false);
        }
    }

    function cancelTrailRequest() {
        trailRequest?.abort();
        trailFailed = false;
    }

    async function selectTrail(trail: Trail) {
        cancelTrailRequest();
        trailRequest = new AbortController();
        const { signal } = trailRequest;
        try {
            const fullTrail = await trails_show(
                trail.iri ? trail.iri.substring(trail.iri.length - 15) : trail.id!,
                handleFromRecordWithIRI(trail),
                undefined,
                "track",
                fetch,
                signal,
            );
            if (signal.aborted) return;
            selectedTrail = fullTrail;
            mapWithElevation?.unHighlightTrail(trail.id!);
            window.scrollTo({ top: 0 });
        } catch {
            if (!signal.aborted) trailFailed = true;
        }
    }

    function highlightTrail(trail: Trail) {
        mapWithElevation?.highlightTrail(trail.id!);
    }

    function unHighlightTrail(trail: Trail) {
        mapWithElevation?.unHighlightTrail(trail.id!);
    }

    function onListScroll(e: Event) {
        const container = e.target as HTMLDivElement;
        if (!nextPageFailed && container.scrollTop + container.clientHeight >= container.scrollHeight * 0.8) {
            void loadNextPage();
        }
    }

    async function loadNextPage() {
        if (refreshing || selectedList || loadingNextPage || pagination.page >= pagination.totalPages) return;
        const { signal } = searchController;
        loadingNextPage = true;
        nextPageFailed = false;
        try {
            const response = await lists_search_filter({ ...filter }, pagination.page + 1, pageSize,
                (url, options) => fetch(url, { ...options, signal }));
            if (signal.aborted) return;
            lists = response.items;
            loadPreview(response.hits, response.page - 1);
            pagination.page = response.page;
            pagination.totalPages = response.totalPages;
        } catch {
            if (!signal.aborted) nextPageFailed = true;
        } finally {
            if (!signal.aborted) loadingNextPage = false;
        }
    }

    async function updateFilter(resetMap: boolean = true) {
        const revision = ++searchRevision;
        cancelTrailRequest();
        searchController.abort();
        loadingNextPage = false;
        nextPageFailed = false;
        previewQueue = Promise.resolve();
        previews = [];
        selectionFailed = false;
        needsFit = true;
        camera = undefined;
        if (choices.length) chooser.closeModal();
        const controller = new AbortController();
        searchController = controller;
        const fetcher: typeof fetch = (url, options) => fetch(url, { ...options, signal: controller.signal });
        loading = lists.length === 0;
        refreshing = true;

        if ((selectedList || selectedTrail) && resetMap) {
            selectedList = null;
            selectedTrail = null;
        }

        pagination.page = 1;
        try {
            const response = await lists_search_filter({ ...filter }, 1, pageSize, fetcher);
            if (revision !== searchRevision) return;
            loadAllListsOnNextBack = false;
            lists = response.items;
            loadPreview(lists, 0);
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
<main class="lists-layout grid grid-cols-1 items-start gap-3 max-w-7xl" class:full-width={listsFullWidth}>
    <ListSearchBar bind:filter wide={listsFullWidth} onwidthtoggle={toggleWidth} onapply={() => updateFilter()} />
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
                                    style:--list-color={overview.colors.get(item.id!)}
                                    onclick={() => setCurrentList(item)}
                                    role="presentation"
                                >
                                    <ListCard list={item}></ListCard>
                                </div>
                            {/each}
                            {#if pagination.page < pagination.totalPages}
                                <LoadMoreButton loading={loadingNextPage} failed={nextPageFailed} disabled={refreshing}
                                    loadingLabel={$_("loading")} error={$_("trail-search-error")} onclick={loadNextPage} />
                            {/if}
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
                    ></ListPanel>
                {:else if selectedList && selectedTrail}
                    <TrailInfoPanel
                        initTrail={selectedTrail}
                        mode="list"
                        onback={back}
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
            {#if mapStatus}
                <div role="status" class="absolute z-10 m-2 rounded bg-white p-2 text-sm text-black">
                    {$_(mapStatus)}
                </div>
            {/if}
            <MapWithElevationMaplibre
                oninit={(instance) => overviewMap = instance}
                onclick={selectFromMap}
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
                    // Focusing the loaded detail also emits onselect.
                    if (selectedList && !selectedTrail) void selectTrail(trail);
                }}
                showInfoPopup={true}
                showTerrain={true}
            ></MapWithElevationMaplibre>
        </div>
    </div>

    <Modal bind:this={chooser} id="list-map-chooser" title={$_("select-list")} onclose={() => choices = []}>
        {#snippet content()}
            {#each choices as item}
                <button class="block w-full p-2 text-left hover:underline" onclick={() => {
                    chooser.closeModal();
                    void setCurrentList(item);
                }}>
                    <span aria-hidden="true" class="inline-block size-3 rounded-full me-2" style:background-color={overview.colors.get(item.id!)}></span>
                    {item.name} · {handleFromRecordWithIRI(item)}
                </button>
            {/each}
        {/snippet}
    </Modal>
    <ConfirmModal
        text={$_("delete-list-confirm")}
        bind:this={confirmModal}
        onconfirm={deleteList}
    ></ConfirmModal>
    {#if selectedList}
        <ListShareModal bind:this={listShareModal} list={selectedList}
        ></ListShareModal>
    {/if}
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
    .list-list-item { position: relative; border: 1px solid rgba(var(--input-border)); border-radius: 1rem; overflow: hidden; }
    .list-list-item::before { content: ""; position: absolute; inset-block: 0; inset-inline-start: 0; width: 5px; background: var(--list-color, transparent); pointer-events: none; }
    #trail-map { position: relative; border: 1px solid rgba(var(--input-border)); border-radius: .9rem; height: 20rem; min-height: 0; min-width: 0; overflow: hidden; }
    @media (width >= 768px) {
        .list-results { grid-template-columns: clamp(360px, 32vw, 440px) minmax(0, 1fr); height: calc(100dvh - 225px); min-height: 280px; }
        #trail-map { height: 100%; }
    }
    @media (max-width: 639px) {
        .lists-layout { width: calc(100% - 1.5rem); }
    }
</style>
