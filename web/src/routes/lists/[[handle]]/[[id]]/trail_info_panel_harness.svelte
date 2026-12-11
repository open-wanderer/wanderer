<script module lang="ts">
    // The props the page handed to the open trail panel.
    export const panel: { props?: Record<string, any> } = {};
</script>

<script lang="ts">
    import { onDestroy } from "svelte";

    const props: Record<string, any> = $props();
    // The props object itself is reactive; its getters stay current.
    // svelte-ignore state_referenced_locally
    panel.props = props;

    onDestroy(() => {
        if (panel.props === props) panel.props = undefined;
    });
</script>

<div data-trail-panel>{props.initTrail.name}</div>
