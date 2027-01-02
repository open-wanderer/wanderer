import type { ListMapPreview, ListMapTrail } from "#lib/models/list_map.ts";
import { decodePolyline } from "#lib/util/polyline_util.ts";
import { assignMapColors } from "#lib/util/map_color.ts";
import type { FeatureCollection, LineString, Point } from "geojson";
import type { GeoJSONSource, Map as TrailMap, MapMouseEvent } from "maplibre-gl";

const source = "list-overview";
const lines = "list-overview-lines";
const markers = "list-overview-markers";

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

export function overviewData(pages: ListMapPreview[], limit: number, listOrder: string[]) {
    const trails = new Map<string, ListMapTrail>();
    for (const page of pages) {
        for (const trail of page.trails) {
            const existing = trails.get(trail.id);
            if (existing) {
                existing.listIds.push(...trail.listIds);
                existing.polyline ??= trail.polyline;
            } else {
                trails.set(trail.id, { ...trail, listIds: [...trail.listIds] });
            }
        }
    }

    const data: FeatureCollection<LineString | Point, { id: string; color?: string }> = { type: "FeatureCollection", features: [] };
    const omitted = new Set<string>();
    let drawn = 0;
    for (const { id, lat, lon, polyline, listIds } of trails.values()) {
        const path = polyline && drawn < limit ? route(polyline) : undefined;
        if (path) {
            drawn++;
            data.features.push({ type: "Feature", properties: { id }, geometry: { type: "LineString", coordinates: path } });
        } else if (valid([lon, lat]) && (lat || lon)) {
            data.features.push({ type: "Feature", properties: { id }, geometry: { type: "Point", coordinates: [lon, lat] } });
        } else {
            // A malformed line or the cross-page line budget can leave a
            // trail without geometry. Keep only complete lists selectable.
            for (const listId of listIds) omitted.add(listId);
        }
    }
    if (omitted.size) {
        for (const [id, trail] of trails) {
            trail.listIds = trail.listIds.filter(id => !omitted.has(id));
            if (!trail.listIds.length) trails.delete(id);
        }
        data.features = data.features.filter(feature => trails.has(feature.properties.id));
    }
    // Shared trails can introduce later lists early. Allocate in card order
    // so appending a page never changes the colors of preceding results.
    const mapped = new Set<string>();
    for (const { listIds } of trails.values()) {
        for (const id of listIds) mapped.add(id);
    }
    const colors = assignMapColors(listOrder.filter(id => mapped.has(id)));
    for (const feature of data.features) {
        const { listIds } = trails.get(feature.properties.id)!;
        feature.properties.color = colors.get(listIds[0]);
    }
    return { data, trails, colors, omittedLists: omitted.size > 0 || pages.some(page => page.omittedLists) };
}

function renderOverview(map: TrailMap, data: FeatureCollection) {
    const existing = map.getSource<GeoJSONSource>(source);
    if (existing) {
        existing.setData(data);
        return;
    }
    if (!data.features.length || !map.isStyleLoaded()) return;
    map.addSource(source, { type: "geojson", data });
    map.addLayer({
        id: lines, type: "line", source, filter: ["==", "$type", "LineString"],
        layout: { "line-cap": "round", "line-join": "round" },
        paint: { "line-width": 4, "line-color": ["get", "color"], "line-opacity": 0.85 },
    });
    map.addLayer({
        id: markers, type: "circle", source, filter: ["==", "$type", "Point"],
        paint: { "circle-radius": 6, "circle-color": ["get", "color"], "circle-stroke-width": 2, "circle-stroke-color": "white" },
    });
}

export function watchOverview(map: TrailMap, data: FeatureCollection) {
    renderOverview(map, data);
    if (!data.features.length) return () => {};
    // A style diff can discard custom sources without another map load.
    const subscription = map.on("idle", () => {
        if (!map.getSource(source)) renderOverview(map, data);
    });
    return () => subscription.unsubscribe();
}

export function hitLists(e: MapMouseEvent, trails: Map<string, ListMapTrail>) {
    const ids = new Set<string>();
    if (e.originalEvent.button !== 0 || !e.target.getLayer(lines)) return ids;
    const { x, y } = e.point;
    const hits = e.target.queryRenderedFeatures([[x - 3, y - 3], [x + 3, y + 3]], { layers: [lines, markers] });
    for (const hit of hits) {
        for (const id of trails.get(hit.properties.id)?.listIds ?? []) ids.add(id);
    }
    return ids;
}
