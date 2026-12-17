import { follows_index } from "#lib/stores/follow_store.ts";
import { profile_follows_index } from "#lib/stores/profile_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import { error, type Load } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";

export const load: Load = async ({ params, fetch, parent }) => {
    if (!params.type || (params.type !== "followers" && params.type !== "following")) {
        throw error(400, "Missing or wrong type");
    }

    // The layout shows only a notice for a suspended profile; nothing is fetched for it.
    if ((await parent()).profile?.suspended) {
        return { follows: { page: 1, perPage: 10, totalItems: 0, totalPages: 0, items: [], next: "" } }
    }

    try {
        const follows = await profile_follows_index(
            params.handle!,
            params.type as "followers" | "following",
            1,
            fetch,
        );
        return { follows }

    } catch (e) {
        if (e instanceof APIError) {
            return error(e.status, e.message)
        }
        throw e
    }
};