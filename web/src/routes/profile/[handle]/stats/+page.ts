import type { SummitLogFilter } from "#lib/models/summit_log.ts";
import { categories_index } from "#lib/stores/category_store.ts";
import { category_preferences_index } from "#lib/stores/category_preference_store.ts";
import { profile_stats_index } from "#lib/stores/profile_store.ts";
import { subcategory_preferences_index } from "#lib/stores/subcategory_preference_store.ts";
import { subcategories_index } from "#lib/stores/subcategory_store.ts";
import { monthDateRange } from "#lib/util/date_util.ts";
import { error, type Load } from "@sveltejs/kit";

export const load: Load = async ({ params, fetch, parent, setHeaders }) => {

    setHeaders({
        "cache-control": "private, no-store",
        vary: "Cookie, Authorization",
    });

    if (!params.handle) {
        error(404, "Not found")
    }

    const parentData = await parent();
    const currentMonth = monthDateRange(new Date());

    const filter: SummitLogFilter = {
        startDate: currentMonth.start,
        endDate: currentMonth.end,
        category: [],
        subcategory: [],
    }

    // The layout shows only a notice for a suspended profile; nothing is fetched for it.
    if (parentData.profile?.suspended) {
        return { activities: [], filter, handle: params.handle, viewerId: parentData.user?.id ?? null }
    }

    await Promise.all([
        categories_index(fetch),
        category_preferences_index(fetch),
        subcategories_index(fetch),
        subcategory_preferences_index(fetch),
    ]);

    try {
        const activities = await profile_stats_index(params.handle, filter, fetch);
        return {
            filter,
            activities,
            handle: params.handle,
            viewerId: parentData.user?.id ?? null,
        }

    } catch (e) {
        return {
            activities: [],
            filter,
            handle: params.handle,
            viewerId: parentData.user?.id ?? null,
        }
    }
};
