import { follows_a_b } from "#lib/stores/follow_store.ts";
import { profile_show } from "#lib/stores/profile_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import { error, type ServerLoad } from "@sveltejs/kit";

export const load: ServerLoad = async ({ params, locals, fetch }) => {

    if (!params.handle) {
        error(404, "Not found")
    }

    try {
        const { actor, profile } = await profile_show(params.handle, fetch);

        if (profile.suspended) {
            return { profile, isOwnProfile: false, follow: null, block: null, actor }
        }

        const isOwnProfile = profile.id === locals.user?.actor;

        const follow = locals.user?.actor ? await follows_a_b(locals.user.actor!, profile.id, fetch) : null
        // The server adds viewer_block to the actor only for the viewer who made the block.
        const block = locals.user?.actor && !isOwnProfile ? actor.viewer_block ?? null : null

        return { profile, isOwnProfile, follow: follow, block, actor }

    } catch (e) {
        if (e instanceof APIError) {
            error(e.status, e.status == 404 ? 'Not found' : e.message);
        } else {
            throw e
        }
    }
};