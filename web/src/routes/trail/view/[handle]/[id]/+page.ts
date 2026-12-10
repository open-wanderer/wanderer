import { loadTrailWithBlock } from "#lib/util/trail_block_load.ts";
import { isHttpError, type Load } from "@sveltejs/kit";

export const load: Load = async (event) => {
    try {
        return await loadTrailWithBlock(event);
    } catch (e) {
        if (isHttpError(e)) {
            throw e;
        }
        console.error(e);
    }
};
