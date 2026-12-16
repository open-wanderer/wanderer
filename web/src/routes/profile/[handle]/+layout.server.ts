import type { ListFilter } from "#lib/models/list.ts";
import { follows_a_b } from "#lib/stores/follow_store.ts";
import { profile_lists_index, profile_show } from "#lib/stores/profile_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import { error, type ServerLoad } from "@sveltejs/kit";

const LIST_FILTER: ListFilter = { q: "", author: "", shared: true, public: true, sort: "created", sortOrder: "-" };

export const load: ServerLoad = async ({ params, locals, fetch }) => {

    if (!params.handle) {
        error(404, "Not found")
    }

    try {
        const { actor, profile } = await profile_show(params.handle, fetch);

        const isOwnProfile = profile.id === locals.user?.actor;

        const [follow, lists] = await Promise.all([
            locals.user?.actor ? follows_a_b(locals.user.actor!, profile.id, fetch) : null,
            profile_lists_index(params.handle, LIST_FILTER, 1, 5, fetch).then((r) => r.items).catch(() => []),
        ]);
        return { profile, isOwnProfile, follow: follow, actor, lists }

    } catch (e) {
        if (e instanceof APIError) {
            error(e.status, e.status == 404 ? 'Not found' : e.message);
        } else {
            throw e
        }
    }
};
