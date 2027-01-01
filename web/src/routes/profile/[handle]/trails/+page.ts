import type { TrailFilter } from "#lib/models/trail.ts";
import { category_preferences_index } from "#lib/stores/category_preference_store.ts";
import { profile_trails_index } from "#lib/stores/profile_store.ts";
import { categories_index } from "#lib/stores/category_store.ts";
import { subcategory_preferences_index } from "#lib/stores/subcategory_preference_store.ts";
import { subcategories_index } from "#lib/stores/subcategory_store.ts";
import { trails_get_filter_values } from "#lib/stores/trail_store.ts";
import { error, type Load } from "@sveltejs/kit";

export const load: Load = async ({ params, fetch, parent }) => {
    if (!params.handle) {
        error(404, "Not found")
    }
    const { actor } = await parent()
    const filterValues = await trails_get_filter_values(fetch).catch(() => ({
        max_distance: 0,
        max_elevation_gain: 0,
        max_elevation_loss: 0,
    }));

    const filter: TrailFilter = {
        q: "",
        category: [],
        subcategory: [],
        tags: [],
        difficulty: [0, 1, 2],
        author: actor.id,
        public: true,
        shared: true,
        liked: false,
        private: true,
        near: {
            radius: 2000,
        },
        distanceMin: 0,
        distanceMax: filterValues.max_distance,
        distanceLimit: filterValues.max_distance,
        elevationGainMin: 0,
        elevationGainMax: filterValues.max_elevation_gain,
        elevationGainLimit: filterValues.max_elevation_gain,
        elevationLossMin: 0,
        elevationLossMax: filterValues.max_elevation_loss,
        elevationLossLimit: filterValues.max_elevation_loss,
        sort: "created",
        sortOrder: "+",
    };
    try {
        const categories = await categories_index(fetch)
        const subcategories = await subcategories_index(fetch)
        await category_preferences_index(fetch)
        await subcategory_preferences_index(fetch)
        const trails = await profile_trails_index(params.handle, filter, 1, 12, fetch)
        return { trails, filter, categories, subcategories }
    } catch (e) {
        return { trails: { hits: {}, items: [], page: 1, totalPages: 0 }, filter, categories: [], subcategories: [] }
    }
};
