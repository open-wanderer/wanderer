<script lang="ts">
    import type { NearbyTrails } from "#lib/stores/home_discovery_store.svelte.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { _ } from "svelte-i18n";
    import SideRow, { trailMeta, trailThumb } from "./side_row.svelte";
    import SideSection from "./side_section.svelte";
    import SkeletonRows from "./skeleton_rows.svelte";

    interface Props {
        /** Null while loading. */
        nearby: NearbyTrails | null;
    }

    let { nearby }: Props = $props();

    let heading = $derived(
        nearby && !nearby.recommended && nearby.origin?.name
            ? $_("near-place", { values: { place: nearby.origin.name } })
            : $_("near-you"),
    );

    function trailHref(trail: Trail) {
        return `/trail/view/@${trail.author}${trail.domain ? `@${trail.domain}` : ""}/${trail.id}`;
    }
</script>

{#if !nearby || nearby.trails.length > 0}
    <SideSection id="nearby" title={heading} busy={!nearby}>
        {#if !nearby}
            <SkeletonRows></SkeletonRows>
        {/if}
        <ul class="side-list">
            {#each nearby?.trails ?? [] as trail (trail.id)}
                <li>
                    <SideRow
                        href={trailHref(trail)}
                        title={trail.name}
                        meta={trailMeta(trail)}
                        image={trailThumb(trail)}
                        placeholder="none"
                    ></SideRow>
                </li>
            {/each}
        </ul>
    </SideSection>
{/if}
