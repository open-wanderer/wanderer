import type { ElevationDirection } from "#lib/models/elevation.ts";
import type { GpxMeasureCollection, GpxMeasurement } from "#lib/models/gpx_measurement.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import type { Tag } from "#lib/models/tag.ts";
import { MAP_MAX_POLYLINES } from "#lib/config/map.ts";
import { defaultTrailSearchAttributes, Trail, type TrailBoundingBox, type TrailFilter, type TrailFilterValues, type TrailSearchResult } from "#lib/models/trail.ts";
import type { Waypoint } from "#lib/models/waypoint.ts";
import { APIError } from "#lib/util/api_util.ts";
import { deepEqual } from "#lib/util/deep_util.ts";
import { attachShareToken, getFileURL, objectToFormData } from "#lib/util/file_util.ts";
import { readTrackWithSize, type DisplayRoute, type TrackCollection } from "#lib/util/track_util.ts";
import { activeTrailDifficultyOptions, noSubcategoryFilterCategory, trailFilterDateBoundary } from "#lib/util/trail_filter_util.ts";
import { TRAIL_SEARCH_LIMIT } from "#lib/config/search.ts";
import { buildTrailSearchBoundsFilter, type TrailSearchBounds } from "#lib/util/trail_search_util.ts";
import * as M from "maplibre-gl";
import type { Hits } from "meilisearch";
import { type AuthRecord, type ListResult, type RecordModel } from "pocketbase";
import { get, writable, type Writable } from "svelte/store";
import { summit_logs_create, summit_logs_delete, summit_logs_update } from "./summit_log_store";
import { categories } from "./category_store";
import { subcategories } from "./subcategory_store";
import { tags_create } from "./tag_store";
import { currentUser } from "./user_store";
import { waypoints_create, waypoints_delete, waypoints_update } from "./waypoint_store";

export async function trails_index(perPage: number = 21, random: boolean = false, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch) {
    const r = await f('/api/v1/trail?' + new URLSearchParams({
        "perPage": perPage.toString(),
        expand: "category,subcategory,subcategory.category,waypoints_via_trail,summit_logs_via_trail,tags",
        sort: random ? "@random" : "",
    }), {
        method: 'GET',
    })
    const response: ListResult<Trail> = await r.json()

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    return response.items;

}

export async function trails_recommend(size: number, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch) {
    const r = await f('/api/v1/trail/recommend?' + new URLSearchParams({
        "size": size.toString(),
    }), {
        method: 'GET',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }
    const response: Hits<TrailSearchResult> = await r.json()

    return searchResultToTrailList(response);

}

/** The most recently created trails by author. */
export async function trails_recent(author: string, size: number, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch): Promise<Trail[]> {
    const r = await f("/api/v1/trail?" + new URLSearchParams({
        filter: `author="${author.replace(/[^A-Za-z0-9]/g, "")}"`,
        sort: "-created",
        perPage: size.toString(),
    }), { method: "GET" });
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }
    const response: ListResult<Trail> = await r.json();
    return response.items;
}

/**
 * Public trails whose start lies within radius meters of a point, the most
 * liked first, leaving out those by excludeAuthor.
 */
export async function trails_nearby(
    near: { lat: number; lon: number },
    size: number,
    radius = 25_000,
    excludeAuthor?: string,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    let filter = `public = true AND _geoRadius(${Number(near.lat)}, ${Number(near.lon)}, ${Number(radius)})`;
    if (excludeAuthor) {
        filter += ` AND author != '${excludeAuthor.replace(/[^A-Za-z0-9]/g, "")}'`;
    }
    const r = await f("/api/v1/search/trails", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            q: "",
            options: {
                filter,
                attributesToRetrieve: defaultTrailSearchAttributes,
                sort: ["like_count:desc"],
                hitsPerPage: size,
                page: 1,
            },
        }),
    });
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }
    const response: TrailSearchResponse = await r.json();
    return searchResultToTrailList(response.hits);
}

type TrailSearchResponse = {
    page: number;
    hitsPerPage: number;
    totalPages: number;
    totalHits: number;
    hits: Hits<TrailSearchResult>;
};

async function searchTrailResults(
    filter: TrailFilter,
    page: number,
    perPage: number,
    f: typeof fetch,
    bounds?: TrailSearchBounds,
): Promise<TrailSearchResponse> {
    let filterText = buildFilterText(get(currentUser), filter, true);
    if (bounds) {
        filterText += ` AND (${buildTrailSearchBoundsFilter(bounds)})`;
    }

    const sort = filter.sort === "relevance" && !filter.q.trim() ? "created" : filter.sort;
    const response = await f("/api/v1/search/trails", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            q: filter.q,
            options: {
                filter: filterText,
                attributesToRetrieve: defaultTrailSearchAttributes,
                ...(sort !== "relevance" ? {
                    sort: [`${sort}:${filter.sortOrder === "+" ? "asc" : "desc"}`],
                } : {}),
                hitsPerPage: perPage,
                page,
            },
        }),
    });

    if (!response.ok) {
        const cause = await response.json();
        throw new APIError(response.status, cause.message, cause.detail);
    }
    const result: TrailSearchResponse = await response.json();
    return {
        ...result,
        totalPages: Math.min(result.totalPages, Math.ceil(TRAIL_SEARCH_LIMIT / perPage)),
    };
}

export async function trails_search_filter(
    filter: TrailFilter,
    page = 1,
    perPage: number,
    f: typeof fetch = fetch,
    bounds?: TrailSearchBounds,
) {
    const result = await searchTrailResults(filter, page, perPage, f, bounds);
    return { ...result, items: await searchResultToTrailList(result.hits) };
}

/** Refresh the loaded prefix after a bulk action without losing its page position. */
export async function trails_search_filter_pages(filter: TrailFilter, pages: number, perPage = 48, f: typeof fetch = fetch) {
    const result = await trails_search_filter(filter, 1, Math.min(TRAIL_SEARCH_LIMIT, Math.max(1, pages) * perPage), f);
    return { ...result, hitsPerPage: perPage,
        page: Math.max(1, Math.ceil(result.items.length / perPage)),
        totalPages: Math.ceil(Math.min(result.totalHits, TRAIL_SEARCH_LIMIT) / perPage) };
}

/** Find the extent of every matching trail, independently of pagination. */
export async function trails_search_bounds(filter: TrailFilter, f: typeof fetch = fetch): Promise<TrailSearchBounds | undefined> {
    const response = await f("/api/v1/search/trails", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            q: filter.q,
            options: {
                filter: `(${buildFilterText(get(currentUser), filter, true)}) AND NOT (min_lat = 0 AND max_lat = 0 AND min_lon = 0 AND max_lon = 0)`,
                limit: 0,
                facets: ["min_lat", "max_lat", "min_lon", "max_lon"],
            },
        }),
    });
    if (!response.ok) {
        const cause = await response.json();
        throw new APIError(response.status, cause.message, cause.detail ?? cause.data);
    }
    const { facetStats } = await response.json();
    const south = facetStats?.min_lat?.min;
    const north = facetStats?.max_lat?.max;
    const west = facetStats?.min_lon?.min;
    const east = facetStats?.max_lon?.max;
    if (![south, north, west, east].every(Number.isFinite)) return;
    const latitude = (north + south) / 2;
    const longitude = (east + west) / 2;
    // Add ten percent on each side and leave room around trails without tracks.
    const halfHeight = Math.max(.005, (north - south) * .6);
    const halfWidth = Math.max(.005, (east - west) * .6);
    return {
        northEast: { lat: Math.min(90, latitude + halfHeight), lng: Math.min(180, longitude + halfWidth) },
        southWest: { lat: Math.max(-90, latitude - halfHeight), lng: Math.max(-180, longitude - halfWidth) },
    };
}

const DETAILED_CACHE_MAX_SIZE = Math.max(200, MAP_MAX_POLYLINES * 10);

let detailedCache = new Map<string, Trail>();
let detailedCacheKey = "";

export function resetMapTrailCache() {
    detailedCache = new Map();
}

function getDetailedCache(detailedCache: Map<string, Trail>, id: string): Trail | undefined {
    const cached = detailedCache.get(id);
    if (!cached) {
        return undefined;
    }

    detailedCache.delete(id);
    // Reinsert the entry so Map iteration order tracks recent usage for LRU eviction.
    detailedCache.set(id, cached);
    return cached;
}

function setDetailedCache(detailedCache: Map<string, Trail>, id: string, trail: Trail) {
    detailedCache.delete(id);
    detailedCache.set(id, trail);

    while (detailedCache.size > DETAILED_CACHE_MAX_SIZE) {
        const oldestKey = detailedCache.keys().next().value;
        if (!oldestKey) {
            break;
        }
        detailedCache.delete(oldestKey);
    }
}

export const trail: Writable<Trail> = writable(new Trail(""));

export const editTrail: Writable<Trail> = writable(new Trail(""));

/** Fetch markers and polylines independently of the already loaded result list. */
export async function trails_search_map_data(
    northEast: M.LngLat,
    southWest: M.LngLat,
    filter: TrailFilter,
    zoom: number = 11,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const user = get(currentUser)

    let filterText: string = "";

    if (filter) {
        filterText = buildFilterText(user, filter, true);
    }

    const cacheKey = JSON.stringify({
        viewer: user?.id,
        q: filter.q,
        filterText,
        sort: filter.sort,
        sortOrder: filter.sortOrder,
    });
    if (cacheKey !== detailedCacheKey) {
        resetMapTrailCache();
        detailedCacheKey = cacheKey;
    }
    // Late responses must only read and populate the cache they started with.
    const requestCache = detailedCache;

    // Fetch server-side clusters and unclustered points for the map.
    let cr = await f("/api/v1/search/trails/cluster", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            southWest: { lat: southWest.lat, lng: southWest.lng },
            northEast: { lat: northEast.lat, lng: northEast.lng },
            zoom,
            q: filter.q,
            filterText,
        })
    });

    if (!cr.ok) {
        const response = await cr.json();
        throw new APIError(cr.status, response.message, response.detail)
    }

    const clusterFeatureCollection = await cr.json();

    const unclusteredFeatures = clusterFeatureCollection.features
        .filter((f: any) => !f.properties.cluster);

    // Extract IDs of visible unclustered points that are large enough to show details for
    const unclusteredIds = unclusteredFeatures
        .filter((f: any) => f.properties.is_large)
        .map((f: any) => f.properties.id);

    // Identify which visible trails are MISSING from the local cache
    const missingIds = unclusteredIds.filter((id: string) => !requestCache.has(id));

    // Only fetch details for missing trails
    if (missingIds.length > 0) {
        const batchSize = 100; // Meilisearch filter length safety
        for (let i = 0; i < missingIds.length; i += batchSize) {
            const batch = missingIds.slice(i, i + batchSize);
            const detailBatchQuery = {
                indexUid: "trails",
                q: "",
                filter: [`id IN [${batch.map((id: string) => `'${id}'`).join(",")}]`],
                attributesToRetrieve: [...defaultTrailSearchAttributes, "polyline"],
                hitsPerPage: batchSize,
            };

            const dr = await f("/api/v1/search/multi", {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ queries: [detailBatchQuery] }),
            });

            if (dr.ok) {
                const detailResult = await dr.json();
                const newTrails = await searchResultToTrailList(detailResult.results[0].hits);
                // Populate cache
                newTrails.forEach(t => {
                    if (t.id) setDetailedCache(requestCache, t.id, t)
                });
            }
        }
    }

    // Convert unclustered hits to lightweight Trail objects for map popups/previews.
    const mapTrails: Trail[] = unclusteredFeatures
        .map((f: any) => {
        const s = f.properties;
        const lat = f.geometry.coordinates[1];
        const lng = f.geometry.coordinates[0];

        const cached = getDetailedCache(requestCache, s.id);
        if (cached) {
            return {
                ...cached,
                lat,
                lon: lng,
                bounding_box_diagonal: s.bounding_box_diagonal ?? cached.bounding_box_diagonal,
                // Strip polyline for small trails so they don't linger as lines when zoomed out
                polyline: s.is_large ? cached.polyline : undefined,
            };
        }

        // Lightweight fallback for map markers
        const t: Trail & RecordModel = {
            id: s.id,
            lat: lat,
            lon: lng,
            name: "",
            author: "",
            photos: [],
            public: true,
            completed: false,
            summit_logs: [],
            waypoints: [],
            tags: [],
            category: "",
            created: new Date(0).toISOString(),
            date: new Date(0).toISOString(),
            updated: new Date(0).toISOString(),
            description: "",
            distance: 0,
            duration: 0,
            elevation_gain: 0,
            elevation_loss: 0,
            location: "",
            bounding_box_diagonal: s.bounding_box_diagonal ?? 0,
            like_count: 0,
            collectionId: "trails",
            collectionName: "trails",
            expand: { author: {} as any }
        };
        return t;
    });

    return { mapTrails, clusters: clusterFeatureCollection };
}

/**
 * What trails_show loads besides the record. "gpx": the full GPX of the trail
 * and of every summit log, for the editor and the GPX download. "track": the
 * server's track of the trail, or its GPX text when the track can't be read,
 * for the display views. "none": the record only. A route loader lets the
 * list map reuse a track after the trail's current metadata has been read.
 */
export type TrailLoad = "none" | "gpx" | "track" | ((trail: Trail) => Promise<DisplayRoute>);

export async function trails_show(
    id: string, handle?: string, share?: string, load: TrailLoad = "none",
    fetcher: typeof fetch = fetch, signal?: AbortSignal,
) {
    const f: typeof fetch = signal
        ? (url, options) => fetcher(url, { ...options, signal })
        : fetcher;
    const r = await f(`/api/v1/trail/${id}?` + new URLSearchParams({
        expand: "category,subcategory,subcategory.category,waypoints_via_trail,summit_logs_via_trail,summit_logs_via_trail.author,trail_share_via_trail.actor,trail_like_via_trail,tags,author",
        ...(handle ? { handle } : {}),
        ...(share ? { share } : {})
    }), {
        method: 'GET',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail ?? response.data)
    }

    const response: Trail = await r.json()

    if (share) {
        attachShareToken([
            response,
            ...(response.expand?.waypoints_via_trail ?? []),
            ...(response.expand?.summit_logs_via_trail ?? []),
        ], share);
    }

    if (load === "track" || typeof load === "function") {
        if (!response.expand) {
            response.expand = {}
        }
        Object.assign(response.expand, typeof load === "function"
            ? await load(response) : await fetchDisplayRoute(response, "trails", f, share));
    } else if (load === "gpx") {
        if (!response.expand) {
            response.expand = {}
        }
        const gpxData: string = await fetchGPX(response, f);
        if (!response.expand) {
            response.expand = {};
        }
        response.expand.gpx_data = gpxData;


        for (const log of response.expand.summit_logs_via_trail ?? []) {
            const gpxData: string = await fetchGPX(log, f);

            if (!log.expand) {
                log.expand = {};
            }
            log.expand.gpx_data = gpxData;
        }
    }

    response.expand!.waypoints_via_trail = response.expand!.waypoints_via_trail || [];
    response.expand!.summit_logs_via_trail = response.expand!.summit_logs_via_trail?.sort((a: SummitLog, b: SummitLog) => Date.parse(a.date) - Date.parse(b.date)) || [];

    // Display-route loading can fall back to an empty track after cancellation.
    signal?.throwIfAborted();
    trail.set(response);

    return response as Trail;
}

/**
 * Asks the server what saving this GPX would store, without saving it.
 * There is no local fallback: a failed preview throws an APIError (or the
 * fetch rejection) so the caller can show it and leave its state alone.
 */
export async function trails_measure(gpx: Blob | string, options: { collection?: GpxMeasureCollection; filename?: string; signal?: AbortSignal } = {}, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch): Promise<GpxMeasurement> {
    const params = new URLSearchParams({ collection: options.collection ?? "trails" });
    if (options.filename) {
        params.set("filename", options.filename);
    }

    const r = await f("/api/v1/gpx/measure?" + params, {
        method: "POST",
        headers: { "content-type": "application/gpx+xml" },
        body: gpx,
        signal: options.signal,
    });

    if (!r.ok) {
        const response = await r.json().catch(() => ({}));
        throw new APIError(r.status, response.message, response.detail);
    }

    return await r.json();
}

export async function trails_create(trail: Trail, photos: File[], gpx: File | Blob | null, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch, user?: AuthRecord, elevationSource?: ElevationDirection) {
    user ??= get(currentUser)
    if (!user) {
        throw Error("Unauthenticated")
    }

    for (const tag of trail.expand?.tags ?? []) {
        if (!tag.id) {
            const model = await tags_create(tag)
            trail.tags.push(model.id!)
        } else {
            trail.tags.push(tag.id)
        }
    }

    trail.author = user.actor

    const formData = objectToFormData(
        { ...trail, difficulty: trail.difficulty ?? "" },
        ["expand", "photos", "_duplicatePhotoSource"],
    )

    // A request-only intent, never stored; set after the trail fields so none can shadow it.
    if (elevationSource) {
        formData.set("elevation_source", elevationSource);
    }

    if (gpx) {
        formData.set("gpx", gpx);
    }

    for (const photo of photos) {
        formData.append("photos", photo)
    }

    let r = await f(`/api/v1/trail/form?` + new URLSearchParams({
        expand: "category,subcategory,subcategory.category,waypoints_via_trail,summit_logs_via_trail,trail_share_via_trail,tags",
    }), {
        method: 'PUT',
        body: formData,
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    let model: Trail = await r.json();

    const createdSummitLogs: SummitLog[] = [];
    for (const summitLog of trail.expand?.summit_logs_via_trail ?? []) {
        summitLog.trail = model.id!;
        createdSummitLogs.push(await summit_logs_create(summitLog, f));
    }

    const createdWaypoints: Waypoint[] = [];
    for (const wp of trail.expand?.waypoints_via_trail ?? []) {
        wp.trail = model.id!;
        createdWaypoints.push(await waypoints_create({
            ...wp,
            marker: undefined,
        }, f, user));
    }

    if (!model.expand) {
        model.expand = {};
    }

    if (createdSummitLogs.length) {
        model.expand.summit_logs_via_trail = [
            ...(model.expand.summit_logs_via_trail ?? []),
            ...createdSummitLogs,
        ];
    }

    if (createdWaypoints.length) {
        model.expand.waypoints_via_trail = [
            ...(model.expand.waypoints_via_trail ?? []),
            ...createdWaypoints,
        ];
    }

    return model;

}

export async function trails_update(oldTrail: Trail, newTrail: Trail, photos?: File[], gpx?: File | Blob | null, exclude?: (keyof Trail)[], elevationSource?: ElevationDirection) {
    newTrail.author = oldTrail.author

    const waypointUpdates = compareObjectArrays<Waypoint>(oldTrail.expand?.waypoints_via_trail ?? [], newTrail.expand?.waypoints_via_trail ?? []);

    for (const addedWaypoint of waypointUpdates.added) {
        addedWaypoint.trail = newTrail.id!
        const model = await waypoints_create({
            ...addedWaypoint,
            marker: undefined,
        },);
    }

    for (const updatedWaypoint of waypointUpdates.updated) {
        const oldWaypoint = oldTrail.expand?.waypoints_via_trail?.find(w => w.id == updatedWaypoint.id);
        const model = await waypoints_update(oldWaypoint!, {
            ...updatedWaypoint,
            marker: undefined,
        });
    }

    for (const deletedWaypoint of waypointUpdates.deleted) {
        const success = await waypoints_delete(deletedWaypoint);
    }

    const summitLogUpdates = compareObjectArrays<SummitLog>(oldTrail.expand?.summit_logs_via_trail ?? [], newTrail.expand?.summit_logs_via_trail ?? []);

    for (const summitLog of summitLogUpdates.added) {
        summitLog.trail = newTrail.id!
        const model = await summit_logs_create(summitLog);
    }

    for (const updatedSummitLog of summitLogUpdates.updated) {
        const oldSummitLog = oldTrail.expand?.summit_logs_via_trail?.find(w => w.id == updatedSummitLog.id);

        const model = await summit_logs_update(oldSummitLog!, updatedSummitLog);
    }

    for (const deletedSummitLog of summitLogUpdates.deleted) {
        const success = await summit_logs_delete(deletedSummitLog);
    }

    const tagUpdates = compareObjectArrays<Tag>(oldTrail.expand?.tags ?? [], newTrail.expand?.tags ?? []);

    for (const tag of tagUpdates.added) {
        if (!tag.id) {
            const model = await tags_create(tag)
            newTrail.tags.push(model.id!)
        } else {
            newTrail.tags.push(tag.id)
        }
    }

    for (const tag of tagUpdates.deleted) {
        newTrail.tags = newTrail.tags.filter(t => t != tag.id);
    }

    const formData = objectToFormData(newTrail, ["expand", ...(exclude ?? [])])

    // A request-only intent, never stored; set after the trail fields so none can shadow it.
    if (elevationSource) {
        formData.set("elevation_source", elevationSource);
    }

    if (gpx) {
        formData.append("gpx", gpx);
    }

    if (photos) {
        for (const photo of photos) {
            formData.append("photos+", photo)
        }
    }

    const deletedPhotos = oldTrail.photos.filter(oldPhoto => !newTrail.photos.find(newPhoto => newPhoto === oldPhoto));

    for (const deletedPhoto of deletedPhotos) {
        formData.append("photos-", deletedPhoto.replace(/^.*[\\/]/, ''));
    }


    const updateUrl = `/api/v1/trail/form/${newTrail.id}?` + new URLSearchParams({
        expand: "category,subcategory,subcategory.category,waypoints_via_trail,summit_logs_via_trail,trail_share_via_trail,tags",
    });

    let r = await fetch(updateUrl, {
        method: 'POST',
        body: formData,
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }


    let model: Trail = await r.json();

    for (const log of model.expand?.summit_logs_via_trail ?? []) {
        if (!log.expand) {
            log.expand = {};
        }
    }

    trail.set(model);

    return model;
}

export async function trails_update_metadata(
    currentTrail: Trail,
    patch: Pick<Partial<Trail>, "name" | "description" | "tags"> & {
        expand?: Pick<NonNullable<Trail["expand"]>, "tags">;
    },
) {
    const tagIds: string[] | undefined = patch.expand?.tags
        ? []
        : patch.tags;

    for (const tag of patch.expand?.tags ?? []) {
        if (!tag.id) {
            const model = await tags_create(tag);
            tagIds!.push(model.id!);
        } else {
            tagIds!.push(tag.id);
        }
    }

    const searchParams = new URLSearchParams(
        tagIds !== undefined ? { expand: "tags" } : {},
    );
    const query = searchParams.toString();
    const url = `/api/v1/trail/${currentTrail.id}${query ? `?${query}` : ""}`;
    const payload = {
        name: patch.name ?? currentTrail.name,
        ...(patch.description !== undefined
            ? { description: patch.description }
            : {}),
        ...(tagIds !== undefined ? { tags: tagIds } : {}),
    };

    const r = await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    const model: Trail = await r.json();
    trail.set(model);

    return model;
}

export async function trails_delete(trail: Trail) {
    const r = await fetch('/api/v1/trail/' + trail.id, {
        method: 'DELETE',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }


    return await r.json();

}

export async function trails_get_filter_values(f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch): Promise<TrailFilterValues> {
    const r = await f('/api/v1/trail/filter', {
        method: 'GET',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    return await r.json();

}

export async function trails_get_bounding_box(f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch): Promise<TrailBoundingBox> {
    const r = await f('/api/v1/trail/bounding-box', {
        method: 'GET',
    })
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    return await r.json();

}

export async function trails_upload(
    file: File,
    ignoreDuplicates: boolean = false,
    onProgress?: (progress: number) => void,
) {
    return new Promise((resolve, reject) => {
        const xhr = new XMLHttpRequest();
        const fd = new FormData();
        fd.append("name", file.name);
        fd.append("file", file);
        fd.append("ignoreDuplicates", ignoreDuplicates ? "true" : "false")

        xhr.open("PUT", "/api/v1/trail/upload", true);

        xhr.upload.onprogress = function (event) {
            if (event.lengthComputable) {
                const percentComplete = (event.loaded / event.total) * 100;
                onProgress?.(percentComplete)
            }
        };

        xhr.onload = async () => {
            const responseText = xhr.responseText;
            const response = responseText ? JSON.parse(responseText) : null;

            if (xhr.status >= 200 && xhr.status < 300) {
                resolve(response);
            } else {
                reject(new APIError(xhr.status, response?.message || "Upload failed", response));
            }
        };

        xhr.onerror = () => {
            reject(new APIError(xhr.status, xhr.statusText));
        };

        xhr.send(fd);
    });
}

export async function fetchGPX(trail: { gpx?: string } & Record<string, any>, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch) {
    if (!trail.gpx) {
        return "";
    }
    const gpxUrl = getFileURL(trail, trail.gpx);
    const response: Response = await f(gpxUrl);
    if (!response.ok) {
        return "";
    }
    const gpxData = await response.text();

    return gpxData
}

/**
 * Reads the track the server derived from a record's GPX. Resolves to
 * undefined whenever there is nothing to draw: the record has no gpx (no
 * request), the server answers 404 (the backfill may not have reached it, silent)
 * or the request or decoding fails (console.warn). fetchDisplayRoute adds the
 * GPX fallback for display views.
 */
export async function fetchTrack(
    record: { id?: string; gpx?: string },
    collection: "trails" | "summit_logs",
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
    share?: string,
): Promise<TrackCollection | undefined> {
    return (await fetchTrackWithSize(record, collection, f, share))?.track;
}

export async function fetchTrackWithSize(
    record: { id?: string; gpx?: string },
    collection: "trails" | "summit_logs",
    f: typeof fetch = fetch,
    share?: string,
    cap?: () => number,
) {
    if (!record.id || !record.gpx) {
        return undefined;
    }
    const kind = collection === "trails" ? "trail" : "summit-log";
    const query = share ? "?" + new URLSearchParams({ share }) : "";
    try {
        const response = await f(`/api/v1/${kind}/${record.id}/track${query}`);
        if (response.status === 404) {
            return undefined;
        }
        return await readTrackWithSize(response, cap);
    } catch (e) {
        if (!(e instanceof DOMException && e.name === "AbortError")) console.warn("Could not read the track", e);
        return undefined;
    }
}

/**
 * What a display view draws for a record: its track, or the GPX text when the
 * track is missing (404, silent) or can't be read (fetchTrack has warned).
 * map_with_elevation_maplibre draws the text through gpx_data. The fallback
 * does its own request with an ok check instead of calling fetchGPX, which
 * returns the text of error responses and would hand GPX.parse a body it throws on.
 * Resolves to {} when the record has no gpx or the GPX can't be read.
 */
export async function fetchDisplayRoute(
    record: { id?: string; gpx?: string; collectionId?: string },
    collection: "trails" | "summit_logs",
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
    share?: string,
): Promise<DisplayRoute> {
    if (!record.gpx) {
        return {};
    }
    const track = await fetchTrack(record, collection, f, share);
    if (track) {
        return { track };
    }
    return fetchDisplayGPX(record, f);
}

export async function fetchDisplayGPX(
    record: { id?: string; gpx?: string; collectionId?: string },
    f: typeof fetch,
): Promise<DisplayRoute> {
    if (!record.gpx) return {};
    try {
        const response = await f(getFileURL(record, record.gpx));
        if (!response.ok) {
            throw new Error(`GPX request failed with status ${response.status}`);
        }
        const text = await response.text();
        return text ? { gpx_data: text } : {};
    } catch (e) {
        console.warn("Could not read the GPX", e);
        return {};
    }
}

export async function searchResultToTrailList(hits: Hits<TrailSearchResult>): Promise<Trail[]> {
    const trails: Trail[] = []
    const categoryById = new Map(get(categories).map((category) => [category.id, category]));
    const subcategoryById = new Map(
        get(subcategories).map((subcategory) => [subcategory.id, subcategory]),
    );

    for (const h of hits) {
        const created = Number(h.created || 0);
        const date = Number(h.date || 0);
        const difficulty = h.difficulty;
        const category = h.category_id ? categoryById.get(h.category_id) : undefined;
        const subcategory = h.subcategory_id
            ? subcategoryById.get(h.subcategory_id)
            : undefined;
        const t: Trail & RecordModel = {
            collectionId: "trails",
            collectionName: "trails",
            updated: new Date(created * 1000).toISOString(),
            author: h.author_name,
            name: h.name,
            photos: h.thumbnail ? [h.thumbnail] : [],
            public: h.public,
            completed: h.completed,
            summit_logs: [],
            waypoints: [],
            tags: h.tags ?? [],
            category: h.category_id ?? "",
            subcategory: h.subcategory_id ?? "",
            created: new Date(created * 1000).toISOString(),
            date: new Date(date * 1000).toISOString(),
            description: h.description,
            difficulty: difficulty === 0 ? "easy" : difficulty === 1 ? "moderate" : difficulty === 2 ? "difficult" : undefined,
            distance: h.distance,
            duration: h.duration,
            moving_duration: h.moving_duration,
            elevation_dem: h.elevation_dem,
            file_has_elevation: h.file_has_elevation,
            elevation_gain: h.elevation_gain,
            elevation_loss: h.elevation_loss,
            id: h.id,
            lat: h._geo.lat,
            lon: h._geo.lng,
            location: h.location,
            gpx: h.gpx,
            polyline: h.polyline,
            bounding_box_diagonal: h.bounding_box_diagonal ?? 0,
            domain: h.domain,
            iri: h.iri,
            thumbnail: 0,
            like_count: h.like_count,
            expand: {
                category: category ?? (h.category
                    ? {
                          id: h.category_id ?? "",
                          name: h.category,
                          icon: h.category_icon,
                      }
                    : undefined),
                subcategory,
                author: {
                    collectionId: "activitypub_actors",
                    is_local: (h.domain?.length ?? 0) == 0,
                    id: h.author,
                    icon: h.author_avatar,
                    preferred_username: h.author_name,
                    domain: h.domain,
                } as any,
                trail_share_via_trail: h.shares?.map(s => ({
                    permission: "view",
                    trail: h.id,
                    actor: s,
                }))
            }
        }


        trails.push(t)
    }

    return trails
}

export function buildFilterText(user: AuthRecord, filter: TrailFilter, includeGeo: boolean): string {
    let filterText: string = "";

    filterText += `distance >= ${Math.floor(filter.distanceMin)} AND elevation_gain >= ${Math.floor(filter.elevationGainMin)} AND elevation_loss >= ${Math.floor(filter.elevationLossMin)}`

    if (filter.distanceMax < filter.distanceLimit) {
        filterText += ` AND distance <= ${Math.ceil(filter.distanceMax)}`
    }

    if (filter.elevationGainMax < filter.elevationGainLimit) {
        filterText += ` AND elevation_gain <= ${Math.ceil(filter.elevationGainMax)}`
    }

    if (filter.elevationLossMax < filter.elevationLossLimit) {
        filterText += ` AND elevation_loss <= ${Math.ceil(filter.elevationLossMax)}`
    }

    const difficulties = activeTrailDifficultyOptions(filter);
    if (difficulties.length) {
        const grades = difficulties.flatMap(({ value }) => value === null ? [] : [value]);
        const rated = grades.length ? `difficulty IN [${grades.join(",")}]` : "";
        const unrated = grades.length < difficulties.length ? "difficulty IS NULL" : "";
        filterText += ` AND ${rated && unrated ? `(${rated} OR ${unrated})` : rated || unrated}`;
    }

    if (filter.author?.length) {
        filterText += ` AND author = ${filter.author}`
    }

    if (filter.public !== undefined || filter.private !== undefined || filter.shared !== undefined) {
        const showPublic = filter.public === undefined || filter.public === true;
        const showPrivate = filter.private === undefined || filter.private === true;
        const visibilityParts: string[] = [];
        if (showPublic) visibilityParts.push("public = TRUE");
        if (showPrivate && user?.actor && (!filter.author?.length || filter.author === user.actor)) {
            visibilityParts.push(`(public = FALSE AND author = ${user.actor})`);
        }
        if (filter.shared === true && user?.actor) {
            visibilityParts.push(`shares = ${user.actor}`);
        }
        filterText += ` AND (${visibilityParts.length ? visibilityParts.join(" OR ") : "public = TRUE AND public = FALSE"})`;
        if (filter.shared === false && user?.actor) {
            filterText += ` AND NOT shares = ${user.actor}`;
        }
    }


    if (filter.liked === true) {
        filterText += ` AND likes = ${user?.actor}`
    }

    const startDate = trailFilterDateBoundary(filter.startDate);
    if (startDate !== undefined) {
        filterText += ` AND date >= ${startDate}`
    }

    const endDate = trailFilterDateBoundary(filter.endDate, true);
    if (endDate !== undefined) {
        filterText += ` AND date < ${endDate}`
    }

    const selectedSubcategoryIds = filter.subcategory ?? [];
    if (filter.category.length > 0 || selectedSubcategoryIds.length > 0) {
        const selectedNoSubcategoryCategoryIds = selectedSubcategoryIds
            .map(noSubcategoryFilterCategory)
            .filter((category): category is string => category !== undefined);
        const selectedRealSubcategoryIds = selectedSubcategoryIds.filter(
            (id) => noSubcategoryFilterCategory(id) === undefined,
        );
        const selectedSubcategoryParentIds = new Set(
            get(subcategories)
                .filter((subcategory) => selectedRealSubcategoryIds.includes(subcategory.id))
                .map((subcategory) => subcategory.category),
        );
        for (const categoryId of selectedNoSubcategoryCategoryIds) {
            selectedSubcategoryParentIds.add(categoryId);
        }
        const categoriesWithoutSubcategoryFilter = filter.category.filter(
            (category) => !selectedSubcategoryParentIds.has(category),
        );
        const categoryParts: string[] = [];

        if (categoriesWithoutSubcategoryFilter.length > 0) {
            const categoryValues = categoriesWithoutSubcategoryFilter
                .map(category => `'${category}'`)
                .join(", ");
            categoryParts.push(`category_id IN [${categoryValues}]`);
        }

        if (selectedNoSubcategoryCategoryIds.length > 0) {
            const noSubcategoryParts = selectedNoSubcategoryCategoryIds.map(
                (category) =>
                    `(category_id = '${category}' AND subcategory_id IS NULL)`,
            );
            categoryParts.push(...noSubcategoryParts);
        }

        if (selectedRealSubcategoryIds.length > 0) {
            const subcategoryValues = selectedRealSubcategoryIds
                .map(subcategory => `'${subcategory}'`)
                .join(", ");
            categoryParts.push(`subcategory_id IN [${subcategoryValues}]`);
        }

        if (categoryParts.length > 0) {
            filterText += ` AND (${categoryParts.join(" OR ")})`;
        }
    }

    if (filter.tags.length > 0) {
        filterText += ` AND (${filter.tags.map(t => `tags = '${t}'`).join(" OR ")})`;
    }

    if (filter.completed !== undefined) {
        filterText += ` AND completed = ${filter.completed}`;
    }

    if (includeGeo
        && typeof filter.near.lat === "number" && Number.isFinite(filter.near.lat)
        && Math.abs(filter.near.lat) <= 90
        && typeof filter.near.lon === "number" && Number.isFinite(filter.near.lon)
        && Math.abs(filter.near.lon) <= 180
        && Number.isFinite(filter.near.radius) && filter.near.radius > 0) {
        filterText += ` AND _geoRadius(${filter.near.lat}, ${filter.near.lon}, ${filter.near.radius})`
    }

    return filterText
}

function compareObjectArrays<T extends { id?: string }>(oldArray: T[], newArray: T[]) {
    const newObjects = [];
    const updatedObjects = [];
    const unchangedObjects = [];
    for (const newObj of newArray) {
        const oldObj = oldArray.find(oldObj => oldObj.id === newObj.id)
        if (!oldObj) {
            newObjects.push(newObj);
        } else if (!deepEqual(newObj, oldObj)) {
            updatedObjects.push(newObj);
        } else {
            unchangedObjects.push(newObj);
        }
    }
    const deletedObjects = oldArray.filter(oldObj => !newArray.find(newObj => newObj.id === oldObj.id));

    return {
        added: newObjects,
        deleted: deletedObjects,
        updated: updatedObjects,
        unchanged: unchangedObjects,
    };
}
