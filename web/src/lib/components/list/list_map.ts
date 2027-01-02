import type { ListMapPreview, ListMapTrail } from "#lib/models/list_map.ts";
import { decodePolyline } from "#lib/util/polyline_util.ts";
import { assignMapColors, mapColor } from "#lib/util/map_color.ts";
import type { Trail } from "#lib/models/trail.ts";
import type { FeatureCollection, LineString, Point } from "geojson";
import type { GeoJSONSource, Map as TrailMap, MapMouseEvent } from "maplibre-gl";

const source = "list-overview";
const lines = "list-overview-lines";
const markers = "list-overview-markers";
const clusters = "list-overview-clusters";
const highlighted = new WeakMap<TrailMap, string>();

function valid([lon, lat]: number[]) {
    return Math.abs(lon) <= 180 && Math.abs(lat) <= 90;
}

function route(encoded: string) {
    // The shared decoder accepts truncated input. Each E5 coordinate delta
    // uses up to six 5-bit groups, with bit 5 indicating continuation.
    let groups = 0;
    let deltas = 0;
    for (let i = 0; i < encoded.length; i++) {
        const value = encoded.charCodeAt(i) - 63;
        if (value < 0 || value > 0x3f) return;
        groups++;
        if (value < 0x20) {
            deltas++;
            groups = 0;
        } else if (groups === 6) return;
    }
    if (groups !== 0 || deltas % 2 !== 0) return;
    const points = decodePolyline(encoded, 5);
    if (points.every(valid) && points.some(([x, y]) => x !== points[0][0] || y !== points[0][1])) return points;
}

type PreviewTrail = Pick<Trail, "id" | "lat" | "lon" | "polyline" | "min_lon" | "min_lat" | "max_lon" | "max_lat"
    | "gpx" | "updated" | "bounding_box_diagonal">;
export type Bounds = [number, number, number, number];
export type DetailRoute = { id: string; gpx: string; updated?: string; bounds: Bounds; diagonal?: number };

function geometry({ polyline, lon, lat }: PreviewTrail, allowLine: boolean): LineString | Point | undefined {
    const path = polyline && allowLine ? route(polyline) : undefined;
    if (path) return { type: "LineString", coordinates: path };
    if (lon != null && lat != null && valid([lon, lat]) && (lat || lon)) {
        return { type: "Point", coordinates: [lon, lat] };
    }
}

// Unlike the overview, a missing position only hides that one member.
export function detailData(trails: PreviewTrail[], limit: number) {
    const data: FeatureCollection<LineString | Point> = { type: "FeatureCollection", features: [] };
    const routes: DetailRoute[] = [];
    let bounds: Bounds | undefined;
    let drawn = 0;
    for (const trail of trails) {
        const { id, min_lon: west, min_lat: south, max_lon: east, max_lat: north } = trail;
        if (!id) continue;
        const shape = geometry(trail, drawn < limit);
        if (!shape) continue;
        if (shape.type === "LineString") drawn++;
        data.features.push({ type: "Feature", properties: { id, color: mapColor(id) }, geometry: shape });
        let box: Bounds;
        if (west != null && south != null && east != null && north != null &&
            west <= east && south <= north && (west || south || east || north) &&
            valid([west, south]) && valid([east, north])) {
            box = [west, south, east, north];
        } else {
            const points = shape.type === "Point" ? [shape.coordinates] : shape.coordinates;
            box = [Infinity, Infinity, -Infinity, -Infinity];
            for (const [x, y] of points) {
                box[0] = Math.min(box[0], x);
                box[1] = Math.min(box[1], y);
                box[2] = Math.max(box[2], x);
                box[3] = Math.max(box[3], y);
            }
        }
        bounds = bounds ? [
            Math.min(bounds[0], box[0]), Math.min(bounds[1], box[1]),
            Math.max(bounds[2], box[2]), Math.max(bounds[3], box[3]),
        ] : box;
        if (trail.gpx) routes.push({ id, gpx: trail.gpx, updated: trail.updated,
            bounds: box, diagonal: trail.bounding_box_diagonal });
    }
    return { data, bounds, routes };
}

export function fitDetail(map: TrailMap, bounds: Bounds) {
    const fit = () => {
        if (!map.getContainer().clientWidth || !map.getContainer().clientHeight) return false;
        map.fitBounds(bounds, { padding: 36, maxZoom: 16, duration: 500 });
        return true;
    };
    if (fit()) return;
    const resize = map.on("resize", () => { if (fit()) resize.unsubscribe(); });
    return () => resize.unsubscribe();
}

export function overviewData(preview: ListMapPreview | undefined, limit: number, listOrder: string[]) {
    const trails = new Map<string, ListMapTrail>();
    const data: FeatureCollection<LineString | Point, { id: string; color?: string; count?: number; expansionZoom?: number }> = { type: "FeatureCollection", features: [] };
    const omitted = new Set<string>();
    let drawn = 0;
    for (const trail of preview?.trails ?? []) {
        const { id, listIds } = trail;
        const shape = geometry(trail, drawn < limit);
        if (!shape) {
            for (const listId of listIds) omitted.add(listId);
            continue;
        }
        if (shape.type === "LineString") drawn++;
        data.features.push({ type: "Feature", properties: { id }, geometry: shape });
        trails.set(id, trail);
    }
    if (omitted.size) {
        for (const [id, trail] of trails) {
            const listIds = trail.listIds.filter(id => !omitted.has(id));
            if (!listIds.length) trails.delete(id);
            else trails.set(id, { ...trail, listIds });
        }
        data.features = data.features.filter(feature => trails.has(feature.properties.id));
    }
    // Shared trails can introduce later lists early. Allocate in card order
    // so appending a page never changes the colors of preceding results.
    const mapped = new Set(preview?.mappedListIds?.filter(id => !omitted.has(id)));
    for (const { listIds } of trails.values()) {
        for (const id of listIds) mapped.add(id);
    }
    const colors = assignMapColors(listOrder.filter(id => mapped.has(id)));
    for (const feature of data.features) {
        const { listIds } = trails.get(feature.properties.id)!;
        feature.properties.color = colors.get(listIds[0]);
    }
    preview?.clusters?.forEach(({ lon, lat, count, expansionZoom }, i) => {
        data.features.push({ type: "Feature", properties: { id: `cluster-${i}`, count, expansionZoom },
            geometry: { type: "Point", coordinates: [lon, lat] } });
    });
    return { data, trails, colors, omittedLists: omitted.size > 0 || Boolean(preview?.omittedLists) };
}

function renderPreview(map: TrailMap, data: FeatureCollection) {
    const existing = map.getSource<GeoJSONSource>(source);
    if (existing) {
        existing.setData(data);
        return;
    }
    if (!data.features.length || !map.isStyleLoaded()) return;
    // Keep the trail ID stable across reorders and line/marker transitions.
    map.addSource(source, { type: "geojson", data, promoteId: "id" });
    map.addLayer({
        id: lines, type: "line", source, filter: ["==", "$type", "LineString"],
        layout: { "line-cap": "round", "line-join": "round" },
        paint: {
            "line-width": ["case", ["boolean", ["feature-state", "highlight"], false], 8, 4],
            "line-color": ["get", "color"], "line-opacity": 0.85,
        },
    });
    map.addLayer({
        id: markers, type: "circle", source, filter: ["all", ["==", "$type", "Point"], ["!has", "count"]],
        paint: {
            "circle-radius": ["case", ["boolean", ["feature-state", "highlight"], false], 10, 6],
            "circle-color": ["get", "color"], "circle-stroke-width": 2, "circle-stroke-color": "white",
        },
    });
    map.addLayer({
        id: clusters, type: "circle", source, filter: ["has", "count"],
        paint: {
            "circle-radius": ["step", ["get", "count"], 16, 100, 20, 1000, 25],
            "circle-color": "#334155", "circle-stroke-width": 2, "circle-stroke-color": "white",
        },
    });
    map.addLayer({
        id: `${clusters}-count`, type: "symbol", source, filter: ["has", "count"],
        layout: {
            "text-field": ["to-string", ["get", "count"]], "text-size": 13,
            "text-font": ["Noto Sans Regular"], "text-allow-overlap": true,
        },
        paint: { "text-color": "white" },
    });
    const id = highlighted.get(map);
    if (id) map.setFeatureState({ source, id }, { highlight: true });
}

export function watchPreview(map: TrailMap, data: FeatureCollection) {
    renderPreview(map, data);
    if (!data.features.length) return () => {};
    // A style diff can discard custom sources without another map load.
    const subscription = map.on("idle", () => {
        if (!map.getSource(source)) renderPreview(map, data);
    });
    return () => subscription.unsubscribe();
}

export function highlightPreview(map?: TrailMap, id?: string) {
    if (!map) return;
    const previous = highlighted.get(map);
    if (previous === id) return;
    if (id) highlighted.set(map, id);
    else highlighted.delete(map);
    if (!map.getSource(source)) return;
    if (previous) map.removeFeatureState({ source, id: previous }, "highlight");
    if (id) map.setFeatureState({ source, id }, { highlight: true });
}

export function watchTrailHover(map: TrailMap, selected: () => string | undefined = () => undefined) {
    let hovered: string | undefined;
    const move = map.on("mousemove", [lines, markers], event => {
        const id = event.features?.[0]?.properties.id;
        if (!id || id === hovered) return;
        hovered = id;
        highlightPreview(map, id);
    });
    const leave = map.on("mouseleave", [lines, markers], () => {
        hovered = undefined;
        highlightPreview(map, selected());
    });
    return () => {
        move.unsubscribe();
        leave.unsubscribe();
        highlightPreview(map);
    };
}

export function hitTrails(e: MapMouseEvent): string[] {
    if (e.originalEvent.button !== 0 || !e.target.getLayer(lines)) return [];
    const { x, y } = e.point;
    const hits = e.target.queryRenderedFeatures([[x - 3, y - 3], [x + 3, y + 3]], { layers: [lines, markers] });
    return hits.map(hit => hit.properties.id);
}

export function hitLists(e: MapMouseEvent, trails: Map<string, ListMapTrail>) {
    const ids = new Set<string>();
    for (const trail of hitTrails(e)) {
        for (const id of trails.get(trail)?.listIds ?? []) ids.add(id);
    }
    return ids;
}

export function expandCluster(e: MapMouseEvent) {
    if (e.originalEvent.button !== 0 || !e.target.getLayer(clusters)) return false;
    const [hit] = e.target.queryRenderedFeatures(e.point, { layers: [clusters] });
    if (hit?.geometry.type !== "Point") return false;
    const [lon, lat] = hit.geometry.coordinates;
    const wrapped = lon + 360 * Math.round((e.lngLat.lng - lon) / 360);
    e.target.easeTo({ center: [wrapped, lat], zoom: Math.max(e.target.getZoom(), hit.properties.expansionZoom) });
    return true;
}
