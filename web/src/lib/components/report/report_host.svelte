<script lang="ts">
    import { beforeNavigate } from "$app/navigation";
    import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
    import { tick } from "svelte";
    import ReportDialog from "./report_dialog.svelte";

    // The dialog belongs to the page it was opened on. A data refresh is no
    // navigation and leaves it open.
    beforeNavigate(() => {
        void handleClose();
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
