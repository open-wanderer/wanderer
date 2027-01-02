import type { Feature, FeatureCollection } from "geojson";
import type { Map as TrailMap } from "maplibre-gl";
import { haversineDistance } from "#lib/models/gpx/utils.ts";
import type { Trail } from "#lib/models/trail.ts";
import { fetchDisplayGPX, fetchTrackWithSize } from "#lib/stores/trail_store.ts";
import { MAX_TRACK_BYTES, type DisplayRoute, type TrackCollection } from "#lib/util/track_util.ts";

const MiB = 1024 * 1024;
const maxAutomatic = 20;
const concurrency = 3;
// Per speculative decode, independent of the server's maximum track size.
const backgroundLimit = 4 * MiB;
const retryDelay = 60_000;

export type Bounds = [number, number, number, number];
export type DetailRoute = { id: string; gpx: string; updated?: string; bounds: Bounds; diagonal?: number };
type Entry = { track: TrackCollection; bytes: number };
type Job = { controller: AbortController; result: Promise<Entry | undefined>; selected: boolean };
type Member = Pick<Trail, "id" | "gpx" | "updated">;
const key = (trail: Member) => JSON.stringify([trail.id, trail.gpx, trail.updated]);

export function drawable(feature: Feature) {
    if (feature?.geometry?.type !== "LineString") return false;
    const points = feature.geometry.coordinates;
    return Array.isArray(points) &&
        points.length >= 2 && points.every(p => Array.isArray(p) &&
            Number.isFinite(p[0]) && Number.isFinite(p[1]) && Math.abs(p[0]) <= 180 && Math.abs(p[1]) <= 90) &&
        points.some(p => p[0] !== points[0][0] || p[1] !== points[0][1]);
}

function intersects([west, south, east, north]: Bounds, [left, bottom, right, top]: Bounds) {
    // MapLibre can display another copy of the world after a pan.
    const offset = 360 * Math.round((left + right - west - east) / 720);
    return east + offset >= left && west + offset <= right && north >= bottom && south <= top;
}

/** Match db/gpx/polyline.go's simplification distance in metres. */
export function candidates(routes: DetailRoute[], viewport: Bounds, metersPerPixel: number) {
    if (!Number.isFinite(metersPerPixel) || metersPerPixel <= 0) return [];
    const [left, bottom, right, top] = viewport;
    const center = (left + right) / 2;
    const ranked = [];
    for (const route of routes) {
        const [west, south, east, north] = route.bounds;
        if (!intersects(route.bounds, viewport)) continue;
        const diagonal = route.diagonal && route.diagonal > 0
            ? route.diagonal : haversineDistance(south, west, north, east);
        const pixels = Math.min(50, Math.max(5, diagonal * 0.002)) / metersPerPixel;
        if (pixels <= 3) continue;
        const distance = haversineDistance((top + bottom) / 2, center, (north + south) / 2, (west + east) / 2);
        ranked.push({ route, pixels, distance });
    }
    return ranked.sort((a, b) => b.pixels - a.pixels || a.distance - b.distance)
        .slice(0, maxAutomatic).map(item => item.route);
}

function viewport(map: TrailMap): Bounds {
    const bounds = map.getBounds();
    return [bounds.getWest(), bounds.getSouth(), bounds.getEast(), bounds.getNorth()];
}

function visible(map: TrailMap, routes: DetailRoute[]) {
    const { clientWidth, clientHeight } = map.getCanvas();
    if (!clientWidth || !clientHeight) return [];
    const x = clientWidth / 2, y = clientHeight / 2, radius = Math.min(50, x);
    const a = map.unproject([x - radius, y]);
    const b = map.unproject([x + radius, y]);
    return candidates(routes, viewport(map),
        haversineDistance(a.lat, a.lng, b.lat, b.lng) / (radius * 2));
}

// Keep preview properties (selection, color) and preserve gaps between GPX segments.
export function refinedData(data: FeatureCollection, tracks: Map<string, TrackCollection>): FeatureCollection {
    if (!tracks.size) return data;
    return {
        type: "FeatureCollection",
        features: data.features.map(feature => {
            const track = tracks.get(feature.properties?.trail ?? feature.properties?.id);
            if (!track) return feature;
            const coordinates = track.features.filter(drawable).map(f => f.geometry.coordinates);
            if (!coordinates.length) return feature;
            return { ...feature, geometry: { type: "MultiLineString", coordinates } };
        }),
    };
}

/** One cache per open list or map. Never put full geometry in search records or SSR data. */
export class TrackRefinement {
    private cache = new Map<string, Entry>();
    private pending = new Map<string, Job>();
    private awaitingMetadata = new Map<string, { job?: Job }>();
    private failed = new Map<string, number>();
    private bytes = 0;
    private ranks = new Map<string, number>();
    private attempted = new Set<string>();
    private finished?: (changed: boolean) => void;

    constructor(private budget = 16 * MiB) {}

    private cached(id: string) {
        const item = this.cache.get(id);
        if (item) {
            this.cache.delete(id);
            this.cache.set(id, item);
        }
        return item;
    }

    private evict(id: string) {
        this.bytes -= this.cache.get(id)!.bytes;
        this.cache.delete(id);
    }

    private remember(id: string, item: Entry) {
        if (item.bytes > this.budget) return;
        this.cache.set(id, item);
        this.bytes += item.bytes;
        // Evict off-screen entries in LRU order, then the lowest-ranked
        // visible candidate, regardless of the order responses arrived in.
        while (this.bytes > this.budget || this.cache.size > 40) {
            let victim = id;
            let worst = -1;
            for (const candidate of this.cache.keys()) {
                const rank = this.ranks.get(candidate);
                if (rank === undefined) {
                    victim = candidate;
                    break;
                }
                if (rank > worst) {
                    worst = rank;
                    victim = candidate;
                }
            }
            this.evict(victim);
        }
    }

    private request(trail: Member, selected = false) {
        const id = key(trail);
        const pending = this.pending.get(id);
        if (pending && !pending.controller.signal.aborted) {
            if (selected) pending.selected = true;
            return pending;
        }
        const controller = new AbortController();
        // Explicit selection retains the normal 64 MiB decoder limit. Limit
        // speculative work separately, even before a route enters the LRU.
        const result = fetchTrackWithSize(trail, "trails",
            (url, options) => fetch(url, { ...options, signal: controller.signal }), undefined,
            () => job.selected ? MAX_TRACK_BYTES : backgroundLimit,
        ).then(item => {
            if (controller.signal.aborted) return;
            if (!item || !item.track.features.some(drawable)) {
                this.failed.set(id, Date.now() + retryDelay);
                return;
            }
            this.failed.delete(id);
            this.remember(id, item);
            return item;
        }).finally(() => {
            if (this.pending.get(id)?.controller === controller) this.pending.delete(id);
            this.finished?.(this.cache.has(id));
        });
        const job: Job = { result, controller, selected };
        this.pending.set(id, job);
        return job;
    }

    // Promote immediately, before trails_show waits for fresh metadata. Keep
    // the result only for the same record version, even if it exceeds the LRU.
    selectionLoader(trail: Trail, signal: AbortSignal) {
        const id = key(trail);
        signal.throwIfAborted();
        const pending = this.pending.get(id);
        const selection: { job?: Job } = {};
        if (pending && !pending.controller.signal.aborted) {
            pending.selected = true;
            selection.job = pending;
        }
        this.awaitingMetadata.set(id, selection);
        const release = () => {
            this.awaitingMetadata.delete(id);
            if (selection.job) selection.job.selected = false;
            signal.removeEventListener("abort", release);
        };
        signal.addEventListener("abort", release, { once: true });
        return (record: Trail) => {
            release();
            return this.select(record, signal, key(record) === id ? selection.job : undefined);
        };
    }

    async select(trail: Trail, signal: AbortSignal, promoted?: Job): Promise<DisplayRoute> {
        signal.throwIfAborted();
        if (!trail.gpx) return {};
        const id = key(trail);
        const cached = this.cached(id);
        if (cached) return { track: cached.track };
        const job = promoted ?? this.request(trail, true);
        job.selected = true;
        const cancel = () => {
            this.attempted.delete(id);
            job.controller.abort();
        };
        signal.addEventListener("abort", cancel, { once: true });
        try {
            const item = await job.result;
            signal.throwIfAborted();
            if (item) return { track: item.track };
            return await fetchDisplayGPX(trail, (url, options) => fetch(url, { ...options, signal }));
        } finally {
            signal.removeEventListener("abort", cancel);
        }
    }

    protected retainMembers(routes: DetailRoute[]) {
        const members = new Set(routes.map(key));
        for (const id of this.cache.keys()) if (!members.has(id)) this.evict(id);
        for (const id of this.failed.keys()) if (!members.has(id)) this.failed.delete(id);
        for (const [id, job] of this.pending) {
            if (!job.selected && !members.has(id)) job.controller.abort();
        }
    }

    // Search results are already debounced by /map. Only its rendered lines
    // are eligible, and panning off screen must not evict cached tracks.
    watchSearch(map: TrailMap, trails: Trail[], data: FeatureCollection, render: (data: FeatureCollection) => void) {
        const members = new Map(trails.map(t => [t.id, t]));
        const routes: DetailRoute[] = [];
        for (const feature of data.features) {
            const trail = members.get(feature.properties?.trail);
            if (!trail?.id || !trail.gpx || feature.geometry.type !== "LineString") continue;
            const bounds: Bounds = [Infinity, Infinity, -Infinity, -Infinity];
            for (const [x, y] of feature.geometry.coordinates) {
                bounds[0] = Math.min(bounds[0], x);
                bounds[1] = Math.min(bounds[1], y);
                bounds[2] = Math.max(bounds[2], x);
                bounds[3] = Math.max(bounds[3], y);
            }
            // Search hits synthesize `updated` from `created`. The GPX
            // filename changes when the uploaded file is replaced.
            routes.push({ id: trail.id, gpx: trail.gpx, bounds, diagonal: trail.bounding_box_diagonal });
        }
        for (const [id, until] of this.failed) {
            if (until <= Date.now()) {
                this.failed.delete(id);
                this.attempted.delete(id);
            }
        }
        return this.watchRoutes(map, routes, data, render, "search");
    }

    protected watchRoutes(map: TrailMap, routes: DetailRoute[], data: FeatureCollection,
        render: (data: FeatureCollection) => void, mode: "list" | "search") {
        let timer: ReturnType<typeof setTimeout> | undefined;
        let frame = 0;
        // A reordering or a return from a trail can reuse already decoded
        // geometry immediately. Network requests always wait for moveend.
        let wanted = mode === "list" && this.cache.size && !map.isMoving() ? visible(map, routes) : [];
        let queue: DetailRoute[] = [];
        let paused = true;
        let drawn: Map<string, TrackCollection> | undefined;
        const draw = () => {
            frame = 0;
            const tracks = new Map<string, TrackCollection>();
            for (const route of wanted) {
                const item = this.cache.get(key(route));
                if (item) tracks.set(route.id, item.track);
            }
            if (drawn?.size === tracks.size && [...tracks].every(([id, track]) => drawn?.get(id) === track)) return;
            drawn = tracks;
            render(refinedData(data, tracks));
        };
        const pump = () => {
            if (paused) return;
            while (queue.length && this.pending.size < concurrency) {
                const route = queue.shift()!;
                const id = key(route);
                // A queued candidate can have been selected and failed since refresh.
                if (!this.pending.has(id) && !this.cached(id) && (this.failed.get(id) ?? 0) <= Date.now()) {
                    this.attempted.add(id);
                    // The click may precede the debounce timer. Retain even a
                    // failed result until the selected version is known.
                    const selection = this.awaitingMetadata.get(id);
                    if (selection) selection.job ??= this.request(route, true);
                    else this.request(route);
                }
            }
        };
        this.finished = changed => {
            if (changed && !paused && !frame) frame = requestAnimationFrame(draw);
            pump();
        };
        const pause = () => {
            paused = true;
            clearTimeout(timer);
            cancelAnimationFrame(frame);
            frame = 0;
            queue = [];
        };
        const moving = () => {
            if (!this.pending.size) return;
            const bounds = viewport(map);
            for (const route of wanted) {
                const id = key(route);
                const job = this.pending.get(id);
                if (job && !job.selected && !intersects(route.bounds, bounds)) {
                    this.attempted.delete(id);
                    job.controller.abort();
                }
            }
        };
        const loadVisible = () => {
            if (map.isMoving()) {
                if (!drawn) draw();
                return;
            }
            wanted = visible(map, routes);
            const ranks = new Map(wanted.map((route, index) => [key(route), index]));
            // Avoid cycling through the same large tracks on every small
            // pan when the candidates together exceed the cache budget.
            for (const id of this.attempted) {
                if (!ranks.has(id) || this.failed.has(id) || ranks.get(id)! < (this.ranks.get(id) ?? Infinity)) {
                    this.attempted.delete(id);
                }
            }
            this.ranks = ranks;
            for (const [id, job] of this.pending) {
                if (!job.selected && !ranks.has(id)) job.controller.abort();
            }
            paused = false;
            queue = wanted.filter(route => {
                const id = key(route);
                return !this.cached(id) && !this.attempted.has(id) && (this.failed.get(id) ?? 0) <= Date.now();
            });
            draw();
            pump();
        };
        const refresh = () => {
            pause();
            timer = setTimeout(loadVisible, 200);
        };
        const start = map.on("movestart", pause);
        const move = map.on("move", moving);
        const end = mode === "list" ? map.on("moveend", refresh) : undefined;
        const resize = mode === "list" ? map.on("resize", refresh) : undefined;
        if (mode === "search") loadVisible();
        else {
            draw();
            refresh();
        }
        return () => {
            pause();
            this.finished = undefined;
            start.unsubscribe();
            move.unsubscribe();
            end?.unsubscribe();
            resize?.unsubscribe();
            // Svelte replaces the watcher synchronously when the editor reorders rows.
            queueMicrotask(() => {
                if (this.finished) return;
                if (mode === "list") {
                    this.ranks.clear();
                    this.attempted.clear();
                }
                for (const [id, job] of this.pending) {
                    if (!job.selected) {
                        this.attempted.delete(id);
                        job.controller.abort();
                    }
                }
            });
        };
    }
}
