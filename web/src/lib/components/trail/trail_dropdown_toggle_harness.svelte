<script lang="ts">
    import type { Trail } from "#lib/models/trail.ts";
    import TrailDropdown from "./trail_dropdown.svelte";

    const { trails }: { trails: Set<Trail> } = $props();
</script>

<TrailDropdown {trails} mode="overview">
    {#snippet toggle({ toggleMenu, isOpen })}
        <button type="button" data-custom aria-expanded={isOpen} onclick={toggleMenu}>menu</button>
    {/snippet}
</TrailDropdown>
