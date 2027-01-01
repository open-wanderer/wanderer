<script lang="ts">
    import ProfileTrails from "./profile_trails.svelte";

    let { data } = $props();
</script>

<!-- The list keeps the trails it has loaded and the selection. Another viewer,
     as after signing out in another tab, or another profile starts anew. -->
{#key `${data.user?.id ?? ""}/${data.filter.author}`}
    <ProfileTrails {data}></ProfileTrails>
{/key}
