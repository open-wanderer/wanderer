import { blocks_for } from "#lib/stores/block_store.ts";
import { trails_show } from "#lib/stores/trail_store.ts";
import { remoteContentError } from "#lib/util/remote_content_error.ts";
import { APIError } from "#lib/util/api_util.ts";
import { error, type Load } from "@sveltejs/kit";

export const load: Load = async ({ params, fetch, url, parent }) => {
    try {
        const trail = await trails_show(params.id!, params.handle, url.searchParams.get("share") ?? undefined, true, fetch)

        const { user } = await parent();
        // Only the viewer's own blocks are readable, so nobody else sees this lookup.
        const block = user?.actor && trail.author !== user.actor ? await blocks_for(trail.author, fetch) : null;

        return { trail, block }
    } catch (e) {
        if (e instanceof APIError) {
            const { message, ...properties } = remoteContentError(e);
            error(e.status, message, properties);
        }
        console.error(e);
    }

};