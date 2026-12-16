<script lang="ts">
    import type { Settings } from "#lib/models/settings.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { trails_nearby, trails_recommend } from "#lib/stores/trail_store.ts";
    import { getFileURL, isVideoURL } from "#lib/util/file_util.ts";
    import { formatDistance, formatElevation } from "#lib/util/format_util.ts";
    import { nearbyOrigin, type NearbyOrigin } from "#lib/util/geolocation_util.ts";
    import { page } from "$app/state";
    import { shuffled } from "#lib/util/array_util.ts";
    import { onMount } from "svelte";
    import { _ } from "svelte-i18n";
    import SideSection from "./side_section.svelte";
    import SkeletonRows from "./skeleton_rows.svelte";

    interface Props {
        settings: Settings | null | undefined;
    }

    let { settings }: Props = $props();

    const SIZE = 3;
    // The most liked nearby trails form the pool the shown ones are drawn from.
    const POOL = 20;

    let origin = $state<NearbyOrigin | null>(null);
    let trails: Trail[] = $state([]);
    let recommended = $state(false);
    let loaded = $state(false);

    onMount(async () => {
        try {
            origin = await nearbyOrigin(settings);
            if (origin) {
                const pool = await trails_nearby(origin, POOL, undefined, page.data.user?.actor);
                trails = shuffled(pool).slice(0, SIZE);
            }
            if (trails.length === 0) {
                recommended = true;
                trails = (await trails_recommend(SIZE)).slice(0, SIZE);
            }
        } catch (e) {
            console.warn(e);
        } finally {
            loaded = true;
        }
    });

    let heading = $derived(
        !recommended && origin?.name
              ? $_("near-place", { values: { place: origin.name } })
              : $_("near-you"),
    );

    function photoOf(trail: Trail) {
        const photo = trail.photos[0];
        return photo && !isVideoURL(photo)
            ? photo
            : undefined;
    }

    function trailHref(trail: Trail) {
        return `/trail/view/@${trail.author}${trail.domain ? `@${trail.domain}` : ""}/${trail.id}`;
    }
</script>

{#if !loaded || trails.length > 0}
    <SideSection id="nearby" title={loaded ? heading : $_("near-you")} busy={!loaded}>
        {#if !loaded}
            <SkeletonRows></SkeletonRows>
        {/if}
        <ul class="side-list">
            {#each trails as trail (trail.id)}
                <li>
                    <a class="side-row" href={trailHref(trail)}>
                        {#if photoOf(trail)}
                            <img class="nearby-thumb" src={getFileURL(trail, photoOf(trail), "100x0")} alt="" loading="lazy" />
                        {/if}
                        <span class="side-row-text">
                            <span class="side-row-title">{trail.name}</span>
                            <span class="side-row-meta">
                                {formatDistance(trail.distance)} · {formatElevation(trail.elevation_gain)}
                            </span>
                        </span>
                    </a>
                </li>
            {/each}
        </ul>
    </SideSection>
{/if}

<style>
    .nearby-thumb {
        flex: none;
        width: 4rem;
        height: 2.75rem;
        border-radius: 0.25rem;
        object-fit: cover;
        background: var(--home-route-ground);
    }
</style>
