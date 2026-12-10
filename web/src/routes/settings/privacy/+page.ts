import { blocks_index } from "#lib/stores/block_store.ts";
import type { Load } from "@sveltejs/kit";

export const load: Load = async ({ fetch }) => {
    try {
        return { blocks: await blocks_index(20, fetch), blocksError: false };
    } catch (e) {
        console.error(e);
        return { blocks: null, blocksError: true };
    }
};
