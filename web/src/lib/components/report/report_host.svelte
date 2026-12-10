<script lang="ts">
    import { beforeNavigate } from "$app/navigation";
    import BlockUserDialog from "#lib/components/block/block_user_dialog.svelte";
    import { closeBlockDialog } from "#lib/stores/block_dialog_store.svelte.ts";
    import { closeReport, reportDialog } from "#lib/stores/report_dialog_store.svelte.ts";
    import { tick } from "svelte";
    import ReportDialog from "./report_dialog.svelte";

    // The dialogs belong to the page they were opened on. A data refresh is no
    // navigation and leaves them open.
    beforeNavigate(() => {
        closeBlockDialog();
        void handleClose();
    });

    // A surface that takes over focus after the dialog, such as the one that
    // shows a block, asks to keep the opener out of it.
    async function handleClose({ restoreFocus = true }: { restoreFocus?: boolean } = {}) {
        const returnFocus = reportDialog.target?.returnFocus;
        closeReport();
        await tick();
        if (restoreFocus && returnFocus?.isConnected) returnFocus.focus();
    }
</script>

{#if reportDialog.target}
    {#key reportDialog.target}
        <ReportDialog target={reportDialog.target} onclose={handleClose} />
    {/key}
{/if}
<BlockUserDialog />
