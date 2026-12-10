<script module lang="ts">
    export interface BlockedGateHarnessApi {
        setBlocked: (blocked: boolean) => void;
    }
</script>

<script lang="ts">
    import { untrack } from "svelte";
    import BlockedGate from "./blocked_gate.svelte";

    const props: { api: BlockedGateHarnessApi } = $props();

    let blocked = $state(true);
    untrack(() => props).api.setBlocked = (value) => (blocked = value);
</script>

<BlockedGate {blocked} acct="author@remote.example" kind="list" onunblock={() => Promise.resolve()}>
    {#snippet children()}
        <div data-testid="record">Record content</div>
    {/snippet}
</BlockedGate>
