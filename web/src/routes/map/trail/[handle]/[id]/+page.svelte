<script lang="ts">
    import { page } from "$app/state";
    import MetaTags from "#lib/components/base/meta_tags.svelte";
    import MapWithElevationMaplibre from "#lib/components/trail/map_with_elevation_maplibre.svelte";
    import TrailBlockGate from "#lib/components/trail/trail_block_gate.svelte";
    import TrailInfoPanel from "#lib/components/trail/trail_info_panel.svelte";
    import { getFileURL } from "#lib/util/file_util.ts";
    import * as M from "maplibre-gl";
    import "photoswipe/style.css";
    import { untrack } from "svelte";
    import { _ } from "svelte-i18n";

    let { data } = $props();

    let trail = $state(untrack(() => data.trail));
    let shownKey = untrack(() => `${data.trail.id}/${!!data.block}`);

    // Client-side navigation to another trail reuses this component, and an
    // unblock turns the filtered trail into the unfiltered one. A reload of the
    // same record keeps the trail the page already shows.
    $effect.pre(() => {
        const key = `${data.trail.id}/${!!data.block}`;
        if (key !== untrack(() => shownKey)) {
            shownKey = key;
            trail = data.trail;
        }
    });

    let markers: M.Marker[] = $state([]);
</script>


<MetaTags
    title={`${data.trail.name} | ${$_("map")} | wanderer`}
    openGraph={{
        title: data.trail.name,
        description: data.trail.description,
        url: page.url.origin + page.url.pathname,
        type: "article",
        article: {
            publishedTime: data.trail.created,
            modifiedTime: data.trail.updated,
            authors: [
                `${page.url.origin}/profile/@${data.trail.expand?.author?.preferred_username ?? ""}`,
            ],
            tags: [...new Set(data.trail.expand?.tags?.map((t) => t.name) ?? [])],
        },
        images: data.trail.photos
            // Link previews can't show SVG, like the generated route image.
            .filter((p) => !p.endsWith(".svg"))
            .map((p) => ({
                url: page.url.origin + getFileURL(data.trail, p),
            })),
    }}
></MetaTags>

<main tabindex="-1">
    <TrailBlockGate
        {trail}
        block={data.block}
        handle={page.params.handle!}
        id={page.params.id!}
        share={page.url.searchParams.get("share") ?? undefined}
    >
        {#snippet children({ trail: shown, showBlocked, onblocked, onunblock })}
            <div class="grid grid-cols-1 md:grid-cols-[458px_1fr] gap-x-1 gap-y-4">
                <div id="panel" class="hidden md:block">
                    <TrailInfoPanel
                        handle={page.params.handle!}
                        initTrail={shown}
                        {showBlocked}
                        {onblocked}
                        {onunblock}
                        {markers}
                        ontrailupdate={(updated) => {
                            if (updated.id === trail.id) {
                                trail = updated;
                            }
                        }}
                    ></TrailInfoPanel>
                </div>
                <div id="trail-details">
                    <MapWithElevationMaplibre
                        trails={[shown]}
                        waypoints={shown.expand?.waypoints_via_trail}
                        activeTrail={0}
                        bind:markers
                        showTerrain={true}
                    ></MapWithElevationMaplibre>
                </div>
            </div>
        {/snippet}
    </TrailBlockGate>
</main>

<style>
    #trail-details,
    #panel {
        height: calc(100vh);
    }
    @media only screen and (min-width: 768px) {
        #trail-details,
        #panel {
            height: calc(100vh - 124px);
        }
    }
</style>
