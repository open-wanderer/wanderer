import { loadTrailWithBlock } from "#lib/util/trail_block_load.ts";
import { isHttpError, redirect, type Load } from "@sveltejs/kit";

export const load: Load = async (event) => {
    let loaded;
    try {
        loaded = await loadTrailWithBlock(event);
    } catch (e) {
        if (isHttpError(e)) {
            throw e;
        }
        console.error(e);
        return;
    }

    // A print view has no notice of its own and a reveal ends with the page it
    // was made on, so a blocked author's trail is printed from nowhere. The
    // trail page shows the notice instead.
    if (loaded.block) {
        redirect(307, event.url.pathname.replace(/\/print\/?$/, "") + event.url.search);
    }

    return { trail: loaded.trail };
};
