import Supercluster from "supercluster";
import { initialListFit, type ListMapCluster, type ListMapOverview, type ListMapPreview } from "#lib/models/list_map.ts";
import type { TrailSearchBounds } from "#lib/util/trail_search_util.ts";

// Estimate the first unpitched MapLibre fit before sending any markers.
// The client checks the actual zoom after fitBounds (e.g. after a resize).
export function fitZoom(bounds: ListMapOverview["bounds"], [width, height]: [number, number]) {
    if (!bounds) return 0;
    const [west, south, east, north] = bounds;
    const y = (lat: number) => Math.asinh(Math.tan(Math.max(-85.051129, Math.min(85.051129, lat)) * Math.PI / 180)) / (2 * Math.PI);
    const span = (size: number) => Math.max(1, size - 2 * initialListFit.padding) / 512;
    return Math.max(0, Math.min(initialListFit.maxZoom, Math.log2(Math.min(
        span(width) / ((east - west) / 360), span(height) / (y(north) - y(south)),
    ))));
}

// Input has already been deduplicated and filtered by list and trail access.
// Only markers compete for cluster membership; lines keep all their list IDs.
export function clusterMarkers(data: ListMapPreview, zoom: number, viewport?: TrailSearchBounds): ListMapPreview {
    // A matching list can contain trails anywhere. Exclude distant starts
    // before indexing so a cluster's center cannot hide an in-view marker.
    const trails = viewport ? data.trails.filter(({ polyline, lon, lat }) => {
        if (polyline) return true;
        const { southWest: sw, northEast: ne } = viewport;
        return lat >= sw.lat && lat <= ne.lat && (sw.lng <= ne.lng
            ? lon >= sw.lng && lon <= ne.lng : lon >= sw.lng || lon <= ne.lng);
    }) : data.trails;
    const markers = trails.filter(t => !t.polyline);
    const level = Math.max(0, Math.floor(zoom));
    const maxZoom = 16;
    const mappedListIds = new Set<string>();
    for (const trail of data.trails) for (const id of trail.listIds) mappedListIds.add(id);
    const result = { ...data, trails, clusterZoom: level, mappedListIds: [...mappedListIds] };
    if (markers.length < 2 || level > maxZoom) return { ...result, clusters: [] };
    const index = new Supercluster<{ index: number }>({ radius: 40, maxZoom });
    index.load(markers.map(({ lon, lat }, i) => ({
        type: "Feature", properties: { index: i }, geometry: { type: "Point", coordinates: [lon, lat] },
    })));
    const clusters: ListMapCluster[] = [];
    const singles = new Set<string>();
    for (const feature of index.getClusters([-180, -90, 180, 90], level)) {
        const props = feature.properties;
        if ("cluster_id" in props) {
            const [lon, lat] = feature.geometry.coordinates;
            clusters.push({ lon, lat, count: props.point_count, expansionZoom: index.getClusterExpansionZoom(props.cluster_id) });
        } else {
            singles.add(markers[props.index].id);
        }
    }
    return {
        ...result, clusters,
        trails: trails.filter(t => t.polyline || singles.has(t.id)),
    };
}
