import type { Asset, AssetLink } from "./asset";
import cryptoRandomString from "crypto-random-string";
import type { Actor } from "./activitypub/actor";
import type { Category } from "./category";
import type { Comment } from "./comment";
import type GPX from "./gpx/gpx";
import type { Subcategory } from "./subcategory";
import { SummitLog } from "./summit_log";
import type { Tag } from "./tag";
import type { TrailLike } from "./trail_like";
import type { TrailShare } from "./trail_share";
import { Waypoint } from "./waypoint";
import { assetIdFromPhotoURL, assetPhotos, assetsFromLinks, linkableAssetLinks } from "#lib/util/asset_link_util.ts";

const defaultTrailDuplicateOptions: TrailDuplicateOptions = {
    waypoints: true,
    summitLogs: false,
    trailPhotos: false,
    waypointPhotos: false,
    summitLogPhotos: false,
};

class Trail {
    id?: string;
    name: string;
    location?: string;
    date?: string;
    public: boolean;
    completed: boolean;
    completed_at?: string;
    distance?: number;
    elevation_gain?: number;
    elevation_loss?: number;
    duration?: number;
    // Moving time in seconds for trails recorded in the Wanderer app; `duration`
    // always means GPX-derived elapsed time.
    moving_duration?: number;
    difficulty?: "easy" | "moderate" | "difficult"
    lat?: number;
    lon?: number;
    thumbnail?: number;
    photos?: string[];
    _assetLinks?: string[];
    gpx?: string;
    created?: string;
    updated?: string;
    category?: string;
    subcategory?: string;
    tags: string[];
    polyline?: string;
    domain?: string;
    iri?: string;
    like_count: number;
    bounding_box_diagonal?: number;
    min_lat?: number;
    max_lat?: number;
    min_lon?: number;
    max_lon?: number;
    expand?: {
        assets_via_trail?: Asset[];
        trail_assets_via_trail?: AssetLink[];
        tags?: Tag[]
        category?: Category;
        subcategory?: Subcategory;
        waypoints_via_trail?: Waypoint[]
        summit_logs_via_trail?: SummitLog[]
        author?: Actor
        comments_via_trail?: Comment[]
        gpx_data?: string
        gpx?: GPX
        trail_share_via_trail?: TrailShare[]
        trail_like_via_trail?: TrailLike[]

    }
    description?: string;
    author: string;

    constructor(name: string,
        params?: {
            id?: string,
            location?: string,
            date?: string,
            public?: boolean,
            completed?: boolean,
            completed_at?: string,
            distance?: number,
            elevation_gain?: number,
            elevation_loss?: number,
            duration?: number,
            moving_duration?: number,
            difficulty?: "easy" | "moderate" | "difficult",
            lat?: number,
            lon?: number,
            thumbnail?: number,
            photos?: string[],
            gpx?: string,
            gpx_data?: string,
            category?: Category,
            subcategory?: Subcategory,
            waypoints?: Waypoint[],
            summit_logs?: SummitLog[],
            comments?: Comment[],
            shares?: TrailShare[],
            tags?: Tag[],
            description?: string,
            created?: string,
            bounding_box_diagonal?: number
        }

    ) {
        this.id = params?.id;
        this.name = name;
        this.location = params?.location;
        this.date = params?.date ?? new Date().toISOString().split('T')[0];
        this.public = params?.public ?? false
        this.completed = params?.completed ?? false,
        this.completed_at = params?.completed_at;
        this.distance = params?.distance ?? 0;
        this.elevation_gain = params?.elevation_gain ?? 0;
        this.elevation_loss = params?.elevation_loss ?? 0;
        this.duration = params?.duration ?? 0;
        this.moving_duration = params?.moving_duration;
        this.difficulty = params?.difficulty ?? "easy";
        this.lat = params?.lat;
        this.lon = params?.lon;
        this.thumbnail = params?.thumbnail ?? 0;
        this.photos = params?.photos ?? [];
        this.tags = [];
        this.gpx = params?.gpx;
        this.category = params?.category?.id;
        this.subcategory = params?.subcategory?.id;
        this.bounding_box_diagonal = params?.bounding_box_diagonal ?? 0;
        this.like_count = 0
        this.expand = {
            category: params?.category,
            subcategory: params?.subcategory,
            waypoints_via_trail: params?.waypoints ?? [],
            summit_logs_via_trail: params?.summit_logs ?? [],
            comments_via_trail: params?.comments ?? [],
            trail_share_via_trail: params?.shares ?? [],
            gpx_data: params?.gpx_data,
            tags: params?.tags
        }
        this.description = params?.description ?? "";
        this.created = params?.created;
        this.author = "000000000000000"
    }

    static from(orig: Trail, actorId?: string, options: Partial<TrailDuplicateOptions> = {}): Trail {
        const duplicateOptions = normalizeTrailDuplicateOptions(options);

        const clonedTrail = new Trail(orig.name, {
            date: orig.date,
            description: orig.description,
            difficulty: orig.difficulty,
            completed: orig.completed,
            completed_at: orig.completed_at,
            distance: orig.distance,
            duration: orig.duration,
            moving_duration: orig.moving_duration,
            elevation_gain: orig.elevation_gain,
            elevation_loss: orig.elevation_loss,
            lat: orig.lat,
            lon: orig.lon,
            location: orig.location,
            public: orig.public,
            tags: orig.expand?.tags,
            category: orig.expand?.category,
            subcategory: orig.expand?.subcategory,
            gpx_data: orig.expand?.gpx_data,
            waypoints: duplicateOptions.waypoints
                ? orig.expand?.waypoints_via_trail?.map((waypoint) =>
                    cloneWaypoint(waypoint, actorId, duplicateOptions),
                )
                : [],
            summit_logs: duplicateOptions.summitLogs
                ? orig.expand?.summit_logs_via_trail?.map((log) =>
                    cloneSummitLog(log, actorId, duplicateOptions),
                )
                : [],
            bounding_box_diagonal: orig.bounding_box_diagonal,
        })
        if (duplicateOptions.trailPhotos) {
            clonedTrail._assetLinks = linkedAssetIds(orig.expand?.trail_assets_via_trail);
            clonedTrail.photos = assetPhotosFromLinks(orig.expand?.trail_assets_via_trail);
            clonedTrail.thumbnail = copiedThumbnailIndex(orig, clonedTrail.photos);
            if (clonedTrail.expand) {
                clonedTrail.expand.assets_via_trail = assetsFromLinks(orig.expand?.trail_assets_via_trail);
            }
        }
        return clonedTrail;
    }
}

function cloneWaypoint(wp: Waypoint, actorId?: string, options?: TrailDuplicateOptions): Waypoint {
    const cloned = new Waypoint(wp.lat, wp.lon, {
        id: cryptoRandomString({ length: 15 }),
        description: wp.description,
        icon: wp.icon,
        name: wp.name,
    });
    cloned.author = actorId ?? wp.author;
    cloned.distance_from_start = wp.distance_from_start;
    if (options?.waypointPhotos) {
        cloned._assetLinks = linkedAssetIds(wp.expand?.waypoint_assets_via_waypoint);
        cloned.photos = assetPhotosFromLinks(wp.expand?.waypoint_assets_via_waypoint);
        cloned.expand = {
            assets_via_waypoint: assetsFromLinks(wp.expand?.waypoint_assets_via_waypoint),
        };
    }
    return cloned;
}

function cloneSummitLog(log: SummitLog, actorId?: string, options?: TrailDuplicateOptions): SummitLog {
    const cloned = new SummitLog(log.date, {
        id: cryptoRandomString({ length: 15 }),
        text: log.text,
        distance: log.distance,
        elevation_gain: log.elevation_gain,
        elevation_loss: log.elevation_loss,
        duration: log.duration,
    });
    cloned.author = actorId ?? log.author;
    cloned.expand = {
        gpx_data: log.expand?.gpx_data,
    };
    if (options?.summitLogPhotos) {
        cloned.expand.assets_via_summit_log = assetsFromLinks(log.expand?.summit_log_assets_via_summit_log);
        cloned._assetLinks = linkedAssetIds(log.expand?.summit_log_assets_via_summit_log);
        cloned.photos = assetPhotosFromLinks(log.expand?.summit_log_assets_via_summit_log);
    }
    return cloned;
}

interface TrailDuplicateOptions {
    waypoints: boolean;
    summitLogs: boolean;
    trailPhotos: boolean;
    waypointPhotos: boolean;
    summitLogPhotos: boolean;
}

function normalizeTrailDuplicateOptions(
    options: Partial<TrailDuplicateOptions> = {},
): TrailDuplicateOptions {
    const normalized = {
        ...defaultTrailDuplicateOptions,
        ...options,
    };

    if (!normalized.waypoints) {
        normalized.waypointPhotos = false;
    }
    if (!normalized.summitLogs) {
        normalized.summitLogPhotos = false;
    }

    return normalized;
}

function hasDuplicatePhotos(options?: TrailDuplicateOptions) {
    return Boolean(
        options?.trailPhotos ||
        options?.waypointPhotos ||
        options?.summitLogPhotos,
    );
}

function linkedAssetIds(links?: AssetLink[]): string[] | undefined {
    const ids = linkableAssetLinks(links, { includeGeneratedRoutePreview: false })
        .map((link) => link.asset)
        .filter((id): id is string => Boolean(id));
    return ids.length ? Array.from(new Set(ids)) : undefined;
}

function assetPhotosFromLinks(links?: AssetLink[]): string[] {
    return assetPhotos(
        assetsFromLinks(links, { includeGeneratedRoutePreview: false }),
        { includeGeneratedRoutePreview: false },
    );
}

// The copy leaves out the route preview, so the original's thumbnail index
// can point at another photo there. Looks the photo up by asset ID instead;
// if the thumbnail was the preview, the copy starts with its first photo.
function copiedThumbnailIndex(orig: Trail, photos: string[]): number {
    const thumbnail = orig.photos?.at(orig.thumbnail ?? 0);
    const assetId = thumbnail ? assetIdFromPhotoURL(thumbnail) : undefined;
    const index = assetId ? photos.findIndex((photo) => assetIdFromPhotoURL(photo) === assetId) : -1;
    return Math.max(index, 0);
}

interface TrailFilter {
    q: string,
    category: string[],
    subcategory: string[],
    tags: string[],
    difficulty: (0 | 1 | 2)[];
    // Without an explicit choice, the legacy selection of all known grades is unrestricted.
    includeUnrated?: boolean;
    author?: string;
    public?: boolean;
    shared?: boolean;
    private?: boolean;
    near: {
        lat?: number,
        lon?: number,
        name?: string,
        radius: number
    }
    distanceMin: number,
    distanceMax: number,
    distanceLimit: number,
    elevationGainMin: number;
    elevationGainMax: number;
    elevationGainLimit: number;
    elevationLossMin: number;
    elevationLossMax: number;
    elevationLossLimit: number;
    startDate?: string;
    endDate?: string;
    completed?: boolean;
    liked?: boolean;
    sort: "relevance" | "name" | "distance" | "duration" | "difficulty" | "elevation_gain" | "elevation_loss" | "like_count" | "created" | "date";
    sortOrder: "+" | "-"
}

interface TrailFilterValues {
    min_distance: number,
    max_distance: number,
    min_elevation_gain: number,
    max_elevation_gain: number,
    min_elevation_loss: number,
    max_elevation_loss: number,
    min_durtation: number,
    max_duration: number,
}

interface TrailBoundingBox {
    max_lat: number,
    min_lat: number,
    max_lon: number,
    min_lon: number,
    has_trails?: boolean,
}


interface TrailSearchResult {
    id: string;
    author: string;
    author_name: string;
    author_avatar: string;
    name: string;
    description: string;
    location: string;
    distance: number;
    elevation_gain: number;
    elevation_loss: number;
    duration: number;
    moving_duration?: number;
    difficulty: 0 | 1 | 2 | null;
    category: string;
    category_id?: string | null;
    category_icon?: string;
    subcategory_id?: string | null;
    is_federated?: boolean;
    federated_category_name?: string | null;
    federated_subcategory_name?: string | null;
    completed: boolean;
    date: number;
    created: number;
    public: boolean;
    thumbnail: string;
    polyline?: string;
    likes?: string[];
    like_count: number;
    shares?: string[];
    tags?: string[]
    domain?: string;
    iri?: string;
    gpx: string;
    bounding_box_diagonal: number;
    _geo: {
        lat: number,
        lng: number
    };
}

export const defaultTrailSearchAttributes = [
    "id",
    "author",
    "author_name",
    "author_avatar",
    "name",
    "description",
    "location",
    "distance",
    "elevation_gain",
    "elevation_loss",
    "duration",
    "moving_duration",
    "difficulty",
    "category",
    "category_id",
    "category_icon",
    "subcategory_id",
    "is_federated",
    "federated_category_name",
    "federated_subcategory_name",
    "completed",
    "date",
    "created",
    "public",
    "thumbnail",
    "domain",
    "gpx",
    "tags",
    "like_count",
    "shares",
    "iri",
    "bounding_box_diagonal",
    "_geo",]


export {
    Trail,
    defaultTrailDuplicateOptions,
    hasDuplicatePhotos,
    normalizeTrailDuplicateOptions,
};

export type {
    TrailBoundingBox,
    TrailDuplicateOptions,
    TrailFilter,
    TrailFilterValues,
    TrailSearchResult,
};
