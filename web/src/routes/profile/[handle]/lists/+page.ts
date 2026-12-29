import type { ListFilter } from "#lib/models/list.ts";
import { profile_lists_index } from "#lib/stores/profile_store.ts";
import { error, type Load } from "@sveltejs/kit";

const PER_PAGE = 12;

const FILTER: ListFilter = { q: "", author: "", shared: true, public: true, sort: "created", sortOrder: "-" };

export const load: Load = async ({ params, fetch }) => {
    if (!params.handle) {
        error(404, "Not found")
    }
    try {
        return { lists: await profile_lists_index(params.handle, FILTER, 1, PER_PAGE, fetch), filter: FILTER, perPage: PER_PAGE }
    } catch (e) {
        return { lists: null, filter: FILTER, perPage: PER_PAGE }
    }
};
