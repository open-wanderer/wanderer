<script module lang="ts">
    import type { Block } from "#lib/models/block.ts";
    import type { Trail } from "#lib/models/trail.ts";

    export interface TrailBlockGateHarnessApi {
        set: (trail: Trail, block: Block | null) => void;
        // What the gate hands its children.
        onblocked?: (block: Block) => Promise<boolean>;
        onunblock?: () => Promise<void>;
    }
</script>

<script lang="ts">
    import { untrack } from "svelte";
    import TrailBlockGate from "./trail_block_gate.svelte";

    const props: { api: TrailBlockGateHarnessApi; trail: Trail; block: Block | null } = $props();

    let trail = $state(untrack(() => props.trail));
    let block: Block | null = $state(untrack(() => props.block));
    untrack(() => props).api.set = (nextTrail, nextBlock) => {
        trail = nextTrail;
        block = nextBlock;
    };
</script>

<TrailBlockGate {trail} {block} handle="author@remote.example" id={trail.id!} share="token">
    {#snippet children(args)}
        {@const _ = Object.assign(untrack(() => props).api, { onblocked: args.onblocked, onunblock: args.onunblock })}
        <div data-testid="record" data-trail={args.trail.name} data-show-blocked={args.showBlocked ?? ""}></div>
    {/snippet}
</TrailBlockGate>
