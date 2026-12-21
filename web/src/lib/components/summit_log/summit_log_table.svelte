<script lang="ts">
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import type { Block } from "#lib/models/block.ts";
    import type { SummitLog } from "#lib/models/summit_log.ts";
    import { onMount, tick } from "svelte";
    import Modal from "../base/modal.svelte";
    import SummitLogTableRow from "./summit_log_table_row.svelte";

    import { page } from "$app/state";
    import type { Trail } from "#lib/models/trail.ts";
    import * as M from "maplibre-gl";
    import { _ } from "svelte-i18n";
    import MapWithElevationMaplibre from "../trail/map_with_elevation_maplibre.svelte";
    import { fetchDisplayRoute } from "#lib/stores/trail_store.ts";
    import { summitLogMapTrail } from "#lib/util/summit_log_track.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import type { ElevationCorrection } from "#lib/models/elevation.ts";

    interface Props {
        summitLogs?: SummitLog[];
        handle: string;
        showCategory?: boolean;
        showTrail?: boolean;
        showAuthor?: boolean;
        showRoute?: boolean;
        showPhotos?: boolean;
        showMenu?: boolean;
        /** The actor the page revealed although the viewer blocked them. */
        blockedAuthor?: string;
        compactElevationHeaders?: boolean;
        categoryColorMap?: Record<string, string>;
        ondelete?: (summitLog: SummitLog) => void;
        onedit?: (summitLog: SummitLog) => void;
        /** Runs after the author of a log was blocked from its menu; `opener` is that log's id. */
        onblocked?: (block: Block, opener: string) => void;
        onunblock?: () => void | Promise<void>;
        onelevationupdate?: (
            summitLog: SummitLog,
            correction: ElevationCorrection,
        ) => void;
    }

    let {
        summitLogs = [],
        handle,
        showCategory = false,
        showTrail = false,
        showAuthor = false,
        showRoute = false,
        showPhotos = false,
        showMenu = false,
        blockedAuthor = undefined,
        compactElevationHeaders = false,
        categoryColorMap = {},
        ondelete,
        onedit,
        onblocked,
        onunblock,
        onelevationupdate,
    }: Props = $props();

    let mapModal: Modal;
    let textModal: Modal;

    let map: M.Map | undefined = $state();

    let trail: Trail | null = $state(null);

    let currentText: string = $state("");

    onMount(async () => {});

    async function openMap(log: SummitLog) {
        if (!log.expand?.track && !log.expand?.gpx_data) {
            // A missing track falls back to the GPX.
            const share = page.url.searchParams.get("share") ?? undefined;
            log.expand = {
                ...(log.expand ?? {}),
                ...(await fetchDisplayRoute(log, "summit_logs", fetch, share)),
            };
        }

        trail = summitLogMapTrail(log, log.expand ?? {});

        mapModal.openModal();
        await tick();
        return;
    }

    async function openText(log: SummitLog) {
        currentText = log.text ?? "";
        textModal.openModal();
    }
</script>

<table class="w-full table-auto">
    <thead class="text-left text-gray-500">
        <tr class="text-sm">
            {#if showPhotos && summitLogs.some((l) => l.photos.length)}
                <th class="w-24"></th>
            {/if}
            <th>{$_("date")}</th>
            <th>{$_("distance")}</th>
            <th
                class:text-center={compactElevationHeaders}
                class:w-12={compactElevationHeaders}
            >
                {#if compactElevationHeaders}
                    <span
                        class="inline-flex w-full justify-center"
                        title={$_("elevation-gain")}
                    >
                        <i
                            class="fa fa-arrow-trend-up text-base"
                            aria-hidden="true"
                        ></i>
                        <span class="sr-only">{$_("elevation-gain")}</span>
                    </span>
                {:else}
                    {$_("elevation-gain")}
                {/if}
            </th>
            <th
                class:text-center={compactElevationHeaders}
                class:w-12={compactElevationHeaders}
            >
                {#if compactElevationHeaders}
                    <span
                        class="inline-flex w-full justify-center"
                        title={$_("elevation-loss")}
                    >
                        <i
                            class="fa fa-arrow-trend-down text-base"
                            aria-hidden="true"
                        ></i>
                        <span class="sr-only">{$_("elevation-loss")}</span>
                    </span>
                {:else}
                    {$_("elevation-loss")}
                {/if}
            </th>
            <th>{$_("duration")}</th>
            {#if showCategory}
                <th
                    class:min-w-40={compactElevationHeaders}
                    class:w-full={compactElevationHeaders}
                >
                    {$_("category")}
                </th>
            {/if}
            {#if showTrail}
                <th>
                    {$_("trail", { values: { n: 1 } })}
                </th>
            {/if}
            {#if summitLogs.some((l) => l.text?.length)}
                <th>{$_("description")}</th>
            {/if}
            {#if showAuthor && summitLogs.some((l) => l.expand?.author)}
                <th>
                    {$_("author", { values: { n: 1 } })}
                </th>
            {/if}
            {#if showRoute && summitLogs.some((l) => l.gpx)}
                <th>
                    {$_("map")}
                </th>
            {/if}
            {#if showMenu && $currentUser}
                <!-- Positioned so that the hidden label stays inside the table's scroll area. -->
                <th class="relative"><span class="sr-only">{$_("actions")}</span></th>
            {/if}
        </tr>
    </thead>
    <tbody>
        {#each summitLogs as log (log.id)}
            <SummitLogTableRow
                {log}
                {handle}
                onopen={(log) => openMap(log)}
                ontext={(log) => openText(log)}
                {showCategory}
                {showTrail}
                {showAuthor}
                {categoryColorMap}
                showPhotos={showPhotos &&
                    summitLogs.some((l) => l.photos.length)}
                showDescription={summitLogs.some((l) => l.text?.length)}
                showRoute={showRoute && summitLogs.some((l) => l.gpx)}
                showMenu={showMenu && !!$currentUser}
                {blockedAuthor}
                {ondelete}
                {onedit}
                {onblocked}
                {onunblock}
                {onelevationupdate}
            ></SummitLogTableRow>
        {/each}
    </tbody>
</table>
{#if !summitLogs.length}
    <p class="text-center w-full my-8 text-gray-500 text-sm">{$_("no-data")}</p>
{/if}
<Modal
    id="summit-log-table-map-modal"
    size="md:min-w-2xl lg:min-w-4xl"
    title=""
    bind:this={mapModal}
>
    {#snippet content()}
        <div id="summit-log-table-map" class="h-[32rem]">
            {#if trail}
                <MapWithElevationMaplibre trails={[trail]} bind:map showTerrain
                ></MapWithElevationMaplibre>
            {/if}
        </div>
    {/snippet}
</Modal>
<Modal
    id="summit-log-table-text-modal"
    size="md:min-w-xl"
    title={$_("description")}
    bind:this={textModal}
>
    {#snippet content()}
        <div class="prose dark:prose-invert">{@html sanitizeHTML(currentText)}</div>
    {/snippet}
</Modal>

<style>
    th {
        padding: 0.5rem 0.5rem;
    }
</style>
