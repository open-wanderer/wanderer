import { profile_feed_index } from "#lib/stores/profile_store.ts";
import { error, type Load } from "@sveltejs/kit";

export const load: Load = async ({ params, fetch }) => {
    if (!params.handle) {
        error(404, "Not found")
    }

    try {
        return { feed: await profile_feed_index(params.handle, 1, 10, fetch) }
    } catch (e) {
        return { feed: null }
    }
};
