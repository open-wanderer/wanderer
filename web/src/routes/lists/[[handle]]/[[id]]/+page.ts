import { browser } from "$app/env";
import { type ListFilter } from "#lib/models/list.ts";
import type { ViewerBlock } from "#lib/models/block.ts";
import { lists_search_filter, lists_show } from "#lib/stores/list_store.ts";
import { remoteContentError } from "#lib/util/remote_content_error.ts";
import { APIError } from "#lib/util/api_util.ts";
import { error, type Load } from "@sveltejs/kit";

export const load: Load = async ({ params, fetch }) => {
    const filter: ListFilter = {
        q: "",
        author: "",
        shared: true,
        public: true,
        sort: "created",
        sortOrder: "+",
    };

    let lists: Awaited<ReturnType<typeof lists_search_filter>>;
    let block: ViewerBlock | null = null;
    if (params.handle && params.id) {
        try {
            const list = await lists_show(params.id, params.handle, fetch)

            lists = { items: [list], page: 1, totalPages: 1, totalHits: 1, hits: [] }

            block = list.viewer_block ?? null;
        } catch (e) {
            if (e instanceof APIError) {
                const { status, message, ...properties } = remoteContentError(e);
                error(status, message, properties);
            }
            throw e
        }
    } else if (browser) {
        lists = await lists_search_filter(filter, 1, undefined, fetch);        
    } else {
        lists = { items: [], page: 1, totalPages: 1, totalHits: 0, hits: [] }
    }

    return { lists, filter, block }
};