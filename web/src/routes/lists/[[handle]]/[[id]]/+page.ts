import { browser } from "$app/env";
import { type ListFilter } from "#lib/models/list.ts";
import { lists_search_page, lists_show } from "#lib/stores/list_store.ts";
import { remoteContentError } from "#lib/util/remote_content_error.ts";
import { APIError } from "#lib/util/api_util.ts";
import { error, type Load } from "@sveltejs/kit";

export const load: Load = async ({ params, fetch, url }) => {
    const filter: ListFilter = {
        q: "",
        author: "",
        shared: true,
        public: true,
        sort: "created",
        sortOrder: "+",
    };

    let lists: Awaited<ReturnType<typeof lists_search_page>>;
    if (params.handle && params.id) {
        try {
            const list = await lists_show(params.id, params.handle, fetch)

            lists = { items: [list], page: 1, totalPages: 1, totalHits: 1, hits: [], incomplete: false }
        } catch (e) {
            if (e instanceof APIError) {
                const { message, ...properties } = remoteContentError(e);
                error(e.status, message, properties);
            }
            throw e
        }
    } else if (browser) {
        lists = await lists_search_page(filter, 1, 30, fetch);
    } else {
        lists = { items: [], page: 1, totalPages: 1, totalHits: 0, hits: [], incomplete: false }
    }

    return { lists, filter }
};
