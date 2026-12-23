<script lang="ts">
    import BlockedGate from "#lib/components/blocked_gate.svelte";
    import type { Block, ViewerBlock } from "#lib/models/block.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { trails_show } from "#lib/stores/trail_store.ts";
    import { focusUnblockedRecord, unblockUser } from "#lib/util/block_util.ts";
    import { tick, type Snippet } from "svelte";
    import { _ } from "svelte-i18n";

    interface Props {
        trail: Trail;
        // The viewer's block on the trail's author, as the trail record carries it.
        block: ViewerBlock | null | undefined;
        handle: string;
        id: string;
        share?: string;
        // `showBlocked` is the author the page revealed, to pass on when the
        // content inside fetches more of the author's records. `onblocked` takes
        // a block made on the page and answers true when it is on the trail's
        // author and the notice replaced the content. `onunblock` is the unblock
        // of the bar above revealed content.
        children: Snippet<
            [
                {
                    trail: Trail;
                    showBlocked: string | undefined;
                    onblocked: (block: Block) => Promise<boolean>;
                    onunblock: () => Promise<void>;
                },
            ]
        >;
    }

    let { trail, block, handle, id, share, children }: Props = $props();

    // A block made on this page stands in for the one the page data does not have
    // yet. Reloading the page would not show the notice: a trail that was only
    // shared with the viewer is gone once its author is blocked.
    let madeHere: { trailId: string | undefined; block: ViewerBlock } | undefined = $state();
    const activeBlock = $derived(
        block ?? (madeHere?.trailId === trail.id ? madeHere?.block : undefined),
    );

    $effect.pre(() => {
        if (madeHere && (block || madeHere.trailId !== trail.id)) {
            madeHere = undefined;
        }
    });

    // Identifies the record and its block state. The revealed trail is only valid
    // for the key it was fetched under, so navigating to another record, or an
    // unblock, drops it without any explicit reset.
    const recordKey = $derived(`${handle}/${trail.id}/${!!activeBlock}`);
    let reveal: { key: string; trail: Trail } | undefined = $state();
    const revealedTrail = $derived(
        reveal?.key === recordKey ? reveal.trail : undefined,
    );

    async function revealTrail() {
        const key = recordKey;
        const revealed = await trails_show(id, handle, share, "track", fetch, {
            showBlocked: trail.author,
        });
        reveal = { key, trail: revealed };
    }

    async function unblock() {
        try {
            await unblockUser(activeBlock!, handle);
        } catch {
            show_toast({
                type: "error",
                icon: "close",
                text: $_("error-unblocking-user"),
            });
            return;
        }
        madeHere = undefined;
        await focusUnblockedRecord();
    }

    async function showMadeBlock(made: Block): Promise<boolean> {
        if (made.blocked !== trail.author) return false;
        madeHere = { trailId: trail.id, block: { id: made.id!, created: made.created ?? "" } };
        await tick();
        document.querySelector<HTMLElement>("[data-blocked-notice] h2")?.focus();
        return true;
    }
</script>

<!-- Nothing inside the gate is mounted before the reveal, so no map, chart or panel loads the blocked author's content. -->
{#key recordKey}
    <div
        class={activeBlock
            ? revealedTrail
                ? "mx-4 mt-4"
                : "mx-4 mt-16"
            : "contents"}
    >
        <BlockedGate
            blocked={!!activeBlock}
            acct={handle}
            kind="trail"
            onunblock={unblock}
            onreveal={revealTrail}
            onhide={() => (reveal = undefined)}
        >
            {@render children({
                trail: revealedTrail ?? trail,
                showBlocked: revealedTrail?.author,
                onblocked: showMadeBlock,
                onunblock: unblock,
            })}
        </BlockedGate>
    </div>
{/key}
