import type { Map as TrailMap } from "maplibre-gl";
import GPX from "#lib/models/gpx/gpx.ts";
import type { Trail } from "#lib/models/trail.ts";
import { drawable, TrackRefinement } from "#lib/util/track_refinement.ts";
import { watchPreview, type detailData } from "./list_map";

// Both views handle errors before replacing the list preview. Keep the parsed
// fallback for the map so a successful GPX response is only parsed once.
export function prepareListRoute(expand: Trail["expand"]) {
    if (expand?.track) return;
    const gpx = expand?.gpx ?? (expand?.gpx_data ? GPX.parse(expand.gpx_data) : undefined);
    if (!expand || !gpx?.toGeoJSON().features.some(drawable)) throw new Error("Missing drawable route");
    expand.gpx = gpx;
}

export class ListTracks extends TrackRefinement {
    watch(map: TrailMap, detail: ReturnType<typeof detailData>, focused?: string) {
        const data = focused ? { ...detail.data,
            features: detail.data.features.filter(f => f.properties?.id !== focused) } : detail.data;
        const routes = detail.routes.filter(route => route.id !== focused);
        this.retainMembers(detail.routes);
        if (!routes.length) return watchPreview(map, data);
        let stop: (() => void) | undefined;
        const cleanup = this.watchRoutes(map, routes, data, preview => {
            stop?.();
            stop = watchPreview(map, preview);
        }, "list");
        return () => {
            cleanup();
            stop?.();
        };
    }
}
