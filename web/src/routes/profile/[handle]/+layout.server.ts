import { blocks_for } from "#lib/stores/block_store.ts";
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
        // Only the viewer's own blocks are readable, so the blocked user never sees this.
        const block = locals.user?.actor && !isOwnProfile ? await blocks_for(profile.id, fetch) : null

        return { profile, isOwnProfile, follow: follow, block, actor }

    } catch (e) {
        if (e instanceof APIError) {
            error(e.status, e.status == 404 ? 'Not found' : e.message);
        } else {
            throw e
        }
    }
};