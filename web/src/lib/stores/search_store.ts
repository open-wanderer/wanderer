import type { ActorSearchResult } from "#lib/models/activitypub/actor.ts";
import type { ViewerBlock } from "#lib/models/block.ts";
import { defaultTrailSearchAttributes, type TrailSearchResult } from "#lib/models/trail.ts";
import { APIError } from "#lib/util/api_util.ts";
import type { Hits, MultiSearchParams, MultiSearchResponse, MultiSearchResult, SearchParams, SearchResponse } from "meilisearch";

export type LocationSearchResult = {
    name: string;
    description: string;
    lat: number;
    lon: number;
    category: string;
    type: string;
}

export type ListSearchResult = {
    id: string;
    author: string;
    author_name: string;
    author_avatar: string;
    avatar?: string;
    created: number;
    description: string;
    name: string;
    elevation_gain: number;
    elevation_loss: number;
    distance: number,
    duration: number,
    domain?: string,
    public: boolean;
    trails: number
    shares?: string[];
    iri?: string;
    viewer_block?: ViewerBlock | null;
}

type NominatimResponse = {
    type: string
    licence: string
    features: Feature[]
}

type Feature = {
    type: string
    properties: Properties
    bbox: number[]
    geometry: Geometry
}

type Address = {
    amenity: string
    road: string
    neighbourhood: string
    suburb: string
    city_district?: string
    city?: string
    town?: string
    hamlet?: string
    village?: string;
    state: string
    "ISO3166-2-lvl4": string
    postcode: string
    country: string
    country_code: string
}
type Properties = {
    place_id: number
    osm_type: string
    osm_id: number
    place_rank: number
    category: string
    type: string
    importance: number
    addresstype: string
    name: string
    display_name: string
    address: Address
}

type Geometry = {
    type: string
    coordinates: number[]
}


export async function searchTrails(q: string, options: SearchParams, f: typeof fetch = fetch): Promise<Hits<TrailSearchResult>> {
    const r = await f("/api/v1/search/trails", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            q,
            options: {
                attributesToRetrieve: defaultTrailSearchAttributes,
                ...options,
            }
        }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const response: SearchResponse<TrailSearchResult> = await r.json();

    return response.hits || []
}

export async function searchLists(q: string, options: SearchParams, f: FetchFunction = fetch): Promise<Hits<ListSearchResult>> {
    const response = await f("/api/v1/search/lists", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ q, options }),
    });
    if (!response.ok) {
        const result = await response.json();
        throw new APIError(response.status, result.message, result.detail);
    }
    const result: SearchResponse<ListSearchResult> = await response.json();
    return result.hits ?? [];
}

export async function searchLocations(q: string, limit?: number, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch): Promise<Hits<LocationSearchResult>> {
    if (!q.trim()) {
        return [];
    }

    const params = new URLSearchParams({
            q,
            format: "geojson",
            addressdetails: "1",
        });
    if (limit !== undefined) {
        params.set("limit", limit.toString());
    }
    const r = await fetchGeocoding("search", params, f);
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }
    const response: NominatimResponse = await r.json();
    return response.features.map(f => ({
        category: f.properties.category,
        type: f.properties.type == "administrative" ? f.properties.addresstype : f.properties.type,
        description: getLocationDescription(f.properties.address),
        name: f.properties.name.length ? f.properties.name : f.properties.display_name,
        lat: f.geometry.coordinates[1],
        lon: f.geometry.coordinates[0],
    }))
}

async function fetchGeocoding(path: string, params: URLSearchParams, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch, signal?: AbortSignal): Promise<Response> {
    const query = params.toString();
    const url = query.length ? `/api/v1/geocoding/${path}?${query}` : `/api/v1/geocoding/${path}`;
    return await f(url, signal ? { signal } : undefined);
}

type ReverseGeocodingOptions = {
    includeRoad?: boolean;
    signal?: AbortSignal;
}

export type ReverseLocationResult = {
    label: string;
    fullLabel: string;
    country: string;
}

export type FetchFunction = (url: RequestInfo | URL, config?: RequestInit) => Promise<Response>;

export async function searchLocationReverse(
    lat: number,
    lon: number,
    options: ReverseGeocodingOptions = {},
    f: FetchFunction = fetch,
) {
    const location = await searchLocationReverseStructured(lat, lon, options, f);
    return location?.fullLabel ?? "";
}

export async function searchLocationReverseStructured(
    lat: number,
    lon: number,
    options: ReverseGeocodingOptions = {},
    f: FetchFunction = fetch,
): Promise<ReverseLocationResult | null> {
    const params = new URLSearchParams({
        lat: String(lat),
        lon: String(lon),
    });
    const r = await fetchGeocoding("reverse", params, f, options.signal);
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }
    const response: NominatimResponse = await r.json();

    if (response.features?.at(0)?.properties.address) {
        return getReverseLocationResult(response.features[0].properties.address, options);
    }
    return null
}

function getReverseLocationResult(
    address: Address,
    options: ReverseGeocodingOptions = {},
): ReverseLocationResult {
    const country = address.country ?? "";
    const label = getLocationDescription(address, { ...options, includeCountry: false });
    const fullLabel = getLocationDescription(address, options);

    return {
        label: label || fullLabel,
        fullLabel,
        country,
    };
}

function getLocationDescription(
    address: Address,
    options: ReverseGeocodingOptions & { includeCountry?: boolean } = {},
) {
    const parts = [];

    if (options.includeRoad && address.road) {
        parts.push(address.road);
    }
    if (address.city) {
        parts.push(address.city);
    } else if (address.town) {
        parts.push(address.town);
    } else if (address.hamlet) {
        parts.push(address.hamlet);
    } else if (address.village) {
        parts.push(address.village);
    }
    if (address.state) {
        parts.push(address.state);
    }
    if (options.includeCountry !== false && address.country) {
        parts.push(address.country);
    }

    return parts.join(", ");
}

export async function searchMulti(options: MultiSearchParams): Promise<MultiSearchResult<any>[]> {

    const locationQueryIndex = options.queries.findIndex(q => q.indexUid === "locations");
    const locationQuery = locationQueryIndex >= 0 ? options.queries[locationQueryIndex] : undefined;
    const queries = locationQueryIndex >= 0
        ? options.queries.filter((_, index) => index !== locationQueryIndex)
        : options.queries;
    const r = await fetch("/api/v1/search/multi", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            ...options,
            queries,
        }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const response: MultiSearchResponse<any> = await r.json();

    if (!response.results) {
        return [];
    }


    if (locationQuery && locationQuery.q !== undefined && locationQuery.q !== null) {
        const locationsResults = await searchLocations(locationQuery.q, locationQuery.limit)
        response.results.splice(locationQueryIndex,
            0,
            { hits: locationsResults, indexUid: "locations", query: locationQuery.q, processingTimeMs: 0 }
        )
    }


    return response.results
}

export async function searchActors(q: string, includeSelf: boolean = true, f: FetchFunction = fetch): Promise<ActorSearchResult[]> {
    try {
        const params = new URLSearchParams({ q, includeSelf: String(includeSelf) });
        const r = await f(`/api/v1/search/actor?${params}`);

        if (!r.ok) {
            return []
        }
        const response: SearchResponse<ActorSearchResult> = await r.json()

        return response.hits
    } catch (e) {
        console.log(e);

        return []
    }
}


/** Resolve a saved author filter by its exact actor ID, without a text search. */
export async function searchActorById(id: string, f: FetchFunction = fetch, signal?: AbortSignal): Promise<ActorSearchResult | null> {
    const response = await f("/api/v1/search/actors", {
        method: "POST",
        signal,
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            q: "",
            options: { filter: `id = ${JSON.stringify(id)}`, limit: 1 },
        }),
    });
    if (!response.ok) throw new Error(`Actor lookup failed: ${response.status}`);
    const result: SearchResponse<ActorSearchResult> = await response.json();
    return result.hits.find(actor => actor.id === id) ?? null;
}
