<script lang="ts">
    import { goto } from "$app/navigation";
    import { page } from "$app/state";
    import type { DropdownItem } from "#lib/components/base/dropdown.svelte";
    import SkeletonCard from "#lib/components/base/skeleton_card.svelte";
    import LoadMoreButton from "#lib/components/base/load_more_button.svelte";
    import Modal from "#lib/components/base/modal.svelte";
    import {
        detailData, expandCluster, fitDetail, highlightPreview, hitLists, hitTrails,
        overviewData, watchPreview, watchTrailHover,
    } from "#lib/components/list/list_map.ts";
    import { MAP_MAX_POLYLINES } from "#lib/config/map.ts";
    import { ListTracks, prepareListRoute } from "#lib/components/list/list_tracks.ts";
    import { initialListFit, type ListMapOverview, type ListMapView } from "#lib/models/list_map.ts";
    import type { TrailSearchBounds } from "#lib/util/trail_search_util.ts";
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
        lists_search_page,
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
    const pageSize = 30;
    let searchController = new AbortController();
    let preview = $state.raw<ListMapOverview>();
    let previewFailed = $state(false);
    let searchFailed = $state(false);
    let viewport = $state.raw<TrailSearchBounds>();
    let scheduled: ReturnType<typeof setTimeout> | undefined;
    let resumeSearch = false;
    let previewRevision = 0;
    let lastArea = "";
    let restoring = false;
    let selectionFailed = $state(false);
    let trailRequest: AbortController | undefined;
    let trailFailed = $state(false);
    let mapStatus = $derived.by(() => {
        if (trailFailed) return "list-trail-open-error";
        if (selectedList) return;
        if (selectionFailed) return "list-open-error";
        if (searchFailed) return "trail-search-error";
        if (previewFailed) return "list-preview-error";
        if (overview.omittedLists) return "list-preview-omitted";
    });
    let opening = false;
    let overview = $derived(overviewData(preview, MAP_MAX_POLYLINES, preview?.hits.map(hit => hit.id) ?? []));
    type Summary = ListMapOverview["hits"][number];
    let choices = $state<Summary[]>([]);
    let remoteSelection = false;
    let chooser: Modal;
    let overviewMap = $state<M.Map>();
    let needsFit = true;
    let camera: M.JumpToOptions | undefined;
    let scrollTop = 0;
    let windowScroll = 0;

    function previewView(): ListMapView {
        if (!needsFit && overviewMap) return { zoom: overviewMap.getZoom() };
        const container = document.getElementById("trail-map");
        return { fit: [container?.clientWidth || 1, container?.clientHeight || 1] };
    }

    async function loadPreview() {
        const { signal } = searchController;
        const revision = ++previewRevision;
        try {
            const result = await lists_map_preview(filter, signal, viewport, previewView());
            if (signal.aborted || revision !== previewRevision) return;
            if (viewport && (result.hits.length !== preview?.hits.length ||
                result.hits.some((hit, i) => hit.id !== preview?.hits[i].id))) {
                // Remote synchronization changed the ranking. Restore the loaded prefix.
                await updateFilter(true, result);
                return;
            }
            preview = result;
            previewFailed = false;
        } catch {
            if (!signal.aborted && revision === previewRevision) previewFailed = true;
        }
    }

    function updateArea(target: M.Map, initial = false) {
        const container = target.getContainer();
        if (!container.clientWidth || !container.clientHeight) return;
        const bounds = target.getBounds();
        const global = bounds.getEast() - bounds.getWest() >= 360;
        const next = {
            northEast: { lat: bounds.getNorth(), lng: global ? 180 : bounds.getNorthEast().wrap().lng },
            southWest: { lat: bounds.getSouth(), lng: global ? -180 : bounds.getSouthWest().wrap().lng },
        };
        const key = [next.northEast.lat, next.northEast.lng, next.southWest.lat, next.southWest.lng]
            .map(n => n.toFixed(7)).join(",");
        const level = Math.max(0, Math.floor(target.getZoom()));
        if (initial || lastArea === key) {
            lastArea = key;
            if (preview?.clusterZoom !== undefined && preview.clusterZoom !== level) void loadPreview();
            return;
        }
        lastArea = key;
        needsFit = false;
        viewport = next;
        clearTimeout(scheduled);
        searchController.abort();
        scheduled = setTimeout(() => void updateFilter(), 200);
    }

    const detail = $derived(detailData(selectedList?.expand?.trails ?? [], MAP_MAX_POLYLINES));
    const tracks = $derived(selectedList ? new ListTracks() : undefined);
    $effect(() => {
        const target = overviewMap;
        if (!target) return;
        if (selectedTrail) return watchPreview(target, { type: "FeatureCollection", features: [] });
        if (tracks) return tracks.watch(target, detail);
        return watchPreview(target, overview.data);
    });

    $effect(() => {
        if (overviewMap && !selectedTrail && detail.bounds) return fitDetail(overviewMap, detail.bounds);
    });

    $effect(() => {
        if (overviewMap && selectedList && !selectedTrail) return watchTrailHover(overviewMap);
    });

    $effect(() => {
        const target = overviewMap;
        if (!target || selectedList || !preview || !needsFit) return;
        const bounds = preview.bounds;
        const fit = () => {
            if (!needsFit || !target.getContainer().clientWidth || !target.getContainer().clientHeight) return;
            needsFit = false;
            target.fitBounds(bounds ?? [-180, -85, 180, 85],
                { ...initialListFit, animate: false }, { initialListFit: true });
        };
        fit();
        if (needsFit) {
            const resize = target.on("resize", fit);
            return () => resize.unsubscribe();
        }
    });

    $effect(() => {
        const target = overviewMap;
        if (!target) return;
        const movement = target.on("movestart", e => {
            if (!selectedList && (e.originalEvent || "geolocateSource" in e)) needsFit = false;
        });
        const end = target.on("moveend", e => {
            if (selectedList || restoring || document.body.style.position === "fixed") return;
            if (needsFit && !e.originalEvent && !("geolocateSource" in e)) return;
            updateArea(target, "initialListFit" in e);
        });
        return () => {
            end.unsubscribe();
            movement.unsubscribe();
        };
    });

    function selectFromMap(event: M.MapMouseEvent) {
        if (selectedTrail || opening) return;
        if (selectedList) {
            const [id] = hitTrails(event);
            const trail = id && selectedList.expand?.trails?.find(t => t.id === id);
            if (trail) void selectTrail(trail);
            return;
        }
        if (expandCluster(event)) return;
        const ids = hitLists(event, overview.trails);
        const matches = preview?.hits.filter(item => ids.has(item.id)) ?? [];
        if (matches.length === 1) void setCurrentList(matches[0]);
        if (matches.length > 1) {
            pauseSearch();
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
            void loadPreview();
        }
        loading = false;
        resizeLayout();
        const searchSize = new ResizeObserver(resizeLayout);
        const search = resultsElement.closest("main")?.querySelector("[data-search-root]");
        if (search) searchSize.observe(search);
        window.addEventListener("resize", resizeLayout);
        window.visualViewport?.addEventListener("resize", resizeLayout);
        return () => {
            clearTimeout(scheduled);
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

    function listHandle(item: List | Summary) {
        return handleFromRecordWithIRI("author_name" in item
            ? { iri: item.iri, expand: { author: { preferred_username: item.author_name } } } : item);
    }

    function pauseSearch() {
        if (!scheduled && !refreshing) return;
        clearTimeout(scheduled);
        scheduled = undefined;
        searchController.abort();
        searchController = new AbortController();
        resumeSearch = true;
        refreshing = false;
        loadingNextPage = false;
    }

    function closeChooser() {
        choices = [];
        if (resumeSearch && !opening && !selectedList) void updateFilter();
    }

    async function setCurrentList(item: List | Summary) {
        if (opening) return;
        pauseSearch();
        opening = true;
        selectionFailed = false;
        const { signal } = searchController;
        try {
            const fullList = await lists_show(item.id!, listHandle(item), fetch, signal);
            if (signal.aborted) return;
            const container = document.getElementById("list-container");
            scrollTop = container?.scrollTop ?? 0;
            windowScroll = window.scrollY;
            if (overviewMap && !needsFit) {
                camera = { center: overviewMap.getCenter(), zoom: overviewMap.getZoom(),
                    bearing: overviewMap.getBearing(), pitch: overviewMap.getPitch() };
            }
            remoteSelection = Boolean(item.iri);
            selectedList = fullList;
            container?.scrollTo({ top: 0 });
            await tick();
            if (selectedList && window.matchMedia("(width < 768px)").matches) {
                resultsElement.scrollIntoView({ block: "start" });
            }
        } catch {
            if (!signal.aborted) {
                selectionFailed = true;
                if (resumeSearch) void updateFilter();
            }
        } finally {
            opening = false;
        }
    }

    async function back() {
        cancelTrailRequest();
        if (selectedTrail) {
            selectedTrail = null;
        } else if (selectedList) {
            restoring = true;
            map?.stop();
            selectedList = null;
            await tick();
            if (camera) map?.jumpTo(camera);
            restoring = false;
            document.getElementById("list-container")?.scrollTo({ top: scrollTop });
            if (!loadAllListsOnNextBack) window.scrollTo({ top: windowScroll });
            if (viewport && overviewMap) updateArea(overviewMap);
            if (resumeSearch || scheduled) {
                await updateFilter();
            } else if (!loadAllListsOnNextBack && remoteSelection) {
                void loadPreview();
            }
        } else {
            return;
        }
        if (!selectedList && loadAllListsOnNextBack) {
            await updateFilter();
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
        const loader = tracks;
        try {
            const fullTrail = await trails_show(
                trail.iri ? trail.iri.substring(trail.iri.length - 15) : trail.id!,
                handleFromRecordWithIRI(trail),
                undefined,
                loader ? loader.selectionLoader(trail, signal) : "track",
                fetch,
                signal,
            );
            if (signal.aborted) return;
            if (fullTrail.gpx) prepareListRoute(fullTrail.expand);
            selectedTrail = fullTrail;
            highlightPreview(overviewMap);
            window.scrollTo({ top: 0 });
        } catch {
            if (!signal.aborted) {
                trailRequest.abort();
                trailFailed = true;
            }
        }
    }

    function onListScroll(e: Event) {
        const container = e.target as HTMLDivElement;
        if (!nextPageFailed && container.scrollTop + container.clientHeight >= container.scrollHeight * 0.8) {
            void loadNextPage();
        }
    }

    async function loadNextPage() {
        if (searchFailed || scheduled || resumeSearch || refreshing || selectedList || loadingNextPage || pagination.page >= pagination.totalPages) return;
        const { signal } = searchController;
        loadingNextPage = true;
        nextPageFailed = false;
        try {
            const response = await lists_search_page({ ...filter }, pagination.page + 1, pageSize,
                (url, options) => fetch(url, { ...options, signal }), viewport ? preview?.hits.map(hit => hit.id) : undefined);
            if (signal.aborted) return;
            if (response.incomplete) {
                await updateFilter(true);
                return;
            }
            const seen = new Set(lists.map(item => item.id));
            lists = [...lists, ...response.items.filter(item => !seen.has(item.id))];
            pagination.page = response.page;
            pagination.totalPages = response.totalPages;
        } catch {
            if (!signal.aborted) nextPageFailed = true;
        } finally {
            if (!signal.aborted) loadingNextPage = false;
        }
    }

    async function updateFilter(keepPages = false, ranked?: ListMapOverview) {
        resumeSearch = false;
        cancelTrailRequest();
        searchController.abort();
        loadingNextPage = false;
        nextPageFailed = false;
        clearTimeout(scheduled);
        scheduled = undefined;
        previewFailed = false;
        searchFailed = false;
        selectionFailed = false;
        if (choices.length) chooser.closeModal();
        const controller = new AbortController();
        searchController = controller;
        const fetcher: typeof fetch = (url, options) => fetch(url, { ...options, signal: controller.signal });
        loading = lists.length === 0;
        refreshing = true;

        if (selectedList || selectedTrail) {
            restoring = true;
            map?.stop();
            selectedList = null;
            selectedTrail = null;
            if (camera) map?.jumpTo(camera);
            restoring = false;
        }
        camera = undefined;

        try {
            const result = ranked ?? (viewport ? await lists_map_preview(filter, controller.signal, viewport, previewView()) : undefined);
            if (controller.signal.aborted) return;
            const size = keepPages ? pageSize * pagination.page : pageSize;
            const response = await lists_search_page({ ...filter }, 1, size, fetcher, result?.hits.map(hit => hit.id));
            if (controller.signal.aborted) return;
            // A record may have disappeared between ranking and card lookup.
            // Recompute once; never present a missing page as an empty search.
            if (response.incomplete) {
                if (keepPages) throw new Error("List results changed");
                await updateFilter(true);
                return;
            }
            loadAllListsOnNextBack = false;
            lists = response.items;
            preview = result;
            if (!result && (lists.length || needsFit)) void loadPreview();
            if (!keepPages) document.getElementById("list-container")?.scrollTo({ top: 0 });
            pagination.page = keepPages ? Math.max(1, Math.ceil(lists.length / pageSize)) : response.page;
            pagination.totalPages = keepPages ? Math.ceil(response.totalHits / pageSize) : response.totalPages;
        } catch {
            if (!controller.signal.aborted) searchFailed = true;
        } finally {
            if (!controller.signal.aborted) { loading = false; refreshing = false; }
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
                            {#if viewport}
                                <p class="p-4">{$_("list-area-empty")}</p>
                            {:else}
                                <EmptyStateSearch width={356}></EmptyStateSearch>
                            {/if}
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
                            {#if !searchFailed && pagination.page < pagination.totalPages}
                                <LoadMoreButton loading={loadingNextPage} failed={nextPageFailed} disabled={refreshing}
                                    loadingLabel={$_("loading")} error={$_("trail-search-error")} onclick={loadNextPage} />
                            {/if}
                        {/if}
                    </div>
                {:else if selectedList && !selectedTrail}
                    <ListPanel
                        list={selectedList}
                        onback={back}
                        onmouseenter={(data) => highlightPreview(overviewMap, data.trail.id)}
                        onmouseleave={() => highlightPreview(overviewMap)}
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
                    {#if searchFailed || previewFailed}
                        <button class="underline" onclick={() => searchFailed ? updateFilter() : loadPreview()}>{$_("trail-search-retry")}</button>
                    {/if}
                </div>
            {/if}
            <MapWithElevationMaplibre
                oninit={(instance) => overviewMap = instance}
                onclick={selectFromMap}
                trails={selectedTrail ? [selectedTrail] : []}
                waypoints={selectedTrailWaypoints}
                bind:map
                bind:markers
                activeTrail={selectedTrailIndex}
                fitBounds={selectedTrail ? "animate" : "off"}
                showInfoPopup={true}
                showTerrain={true}
            ></MapWithElevationMaplibre>
        </div>
    </div>

    <Modal bind:this={chooser} id="list-map-chooser" title={$_("select-list")} onclose={closeChooser}>
        {#snippet content()}
            {#each choices as item}
                <button class="block w-full p-2 text-left hover:underline" onclick={() => {
                    chooser.closeModal();
                    void setCurrentList(item);
                }}>
                    <span aria-hidden="true" class="inline-block size-3 rounded-full me-2" style:background-color={overview.colors.get(item.id!)}></span>
                    {item.name} · {listHandle(item)}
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
