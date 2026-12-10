<script lang="ts">
    import { page } from "$app/state";
    import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
    import { tick } from "svelte";
    import ReportDialog from "./report_dialog.svelte";

    let lastPath = page.url.pathname;

    // The dialog belongs to the page it was opened on.
    $effect(() => {
        const path = page.url.pathname;
        if (path !== lastPath) {
            lastPath = path;
            closeReport();
        }
    });

    async function handleClose() {
        const returnFocus = reportDialog.target?.returnFocus;
        closeReport();
        await tick();
        if (returnFocus?.isConnected) returnFocus.focus();
    }
</script>

{#if reportDialog.target}
    {#key reportDialog.target}
        <ReportDialog target={reportDialog.target} onclose={handleClose} />
    {/key}
{/if}
