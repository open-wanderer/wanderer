<script lang="ts">
    import type { Block } from "#lib/models/block.ts";
    import type { ListResult } from "pocketbase";

    interface Props {
        initial: ListResult<Block> | null;
        error?: boolean;
    }

    let { initial, error = false }: Props = $props();
</script>
