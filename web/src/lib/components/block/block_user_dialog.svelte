<script lang="ts">
    import ConfirmModal from "#lib/components/confirm_modal.svelte";
    import { blockDialog, closeBlockDialog, runBlock } from "#lib/stores/block_dialog_store.svelte.ts";
    import { finishBlock, showBlockError } from "#lib/util/block_util.ts";
    import { tick, untrack } from "svelte";
    import { _ } from "svelte-i18n";
    import BlockEffects from "./block_effects.svelte";

    let modal: ConfirmModal | undefined = $state();
    const request = $derived(blockDialog.target);

    // A request mounts a fresh dialog, which opens as soon as it exists.
    $effect(() => {
        const opening = modal;
        if (opening) untrack(() => opening.openModal());
    });

    async function giveFocusBack(element: HTMLElement | null | undefined) {
        await tick();
        if (element?.isConnected && !(element as HTMLButtonElement).disabled) element.focus();
    }

    function cancel() {
        const returnFocus = blockDialog.target?.returnFocus;
        closeBlockDialog();
        void giveFocusBack(returnFocus);
    }

    async function confirm() {
        const current = blockDialog.target;
        if (!current) return;
        closeBlockDialog();

        const result = await runBlock(current.actorId);
        if (result.outcome === "blocked") {
            await finishBlock(result.block, current.acct, current.onblocked);
        } else if (result.outcome !== "busy") {
            showBlockError(result.outcome);
            await giveFocusBack(current.returnFocus);
        }
    }
</script>

{#if request}
    {#key request}
        <ConfirmModal
            bind:this={modal}
            title={$_("block-confirm-title", { values: { acct: request.acct } })}
            text={$_("block-confirm-lead", { values: { acct: request.acct } })}
            action="block-user"
            deny="block-cancel"
            initialFocus="deny"
            onconfirm={confirm}
            oncancel={cancel}
        >
            <div class="max-h-[50dvh] overflow-y-auto space-y-4">
                <p class="wrap-anywhere">
                    {$_("block-confirm-lead", { values: { acct: request.acct } })}
                </p>
                <BlockEffects />
            </div>
        </ConfirmModal>
    {/key}
{/if}
