import type { Trail } from "#lib/models/trail.ts";
import { categories_index } from "#lib/stores/category_store.ts";
import { feed_index } from "#lib/stores/feed_store.ts";
import { subcategories_index } from "#lib/stores/subcategory_store.ts";
import { trails_recommend } from "#lib/stores/trail_store.ts";
import type { PageLoad } from "./$types";

function logError(e: unknown) {
    if (!(e instanceof Error) || e.message !== "Unauthorized") {
        console.error(e)
    }
}

export const load: PageLoad = async ({ data, fetch, parent }) => {
    const { user } = await parent();

    try {
        await categories_index(fetch)
        await subcategories_index(fetch)
    } catch (e) {
        logError(e)
    }

    // Each request fails on its own: a feed error must not empty the trails,
    // and logged-out visitors have no feed to load. Without a first page the
    // home feed loads it in the browser, where a failure can be retried.
    const [feed, trails] = await Promise.all([
        user
            ? feed_index(1, 10, fetch).catch((e) => {
                logError(e)
                return null
            })
            : Promise.resolve(null),
        user
            ? Promise.resolve([] as Trail[])
            : trails_recommend(24, fetch).catch((e) => {
                logError(e)
                return [] as Trail[]
            }),
    ]);

    return { trails: trails ?? [], feed, about: data.about, connected: data.connected }
};
