import type { MapMouseEvent, StyleSpecification } from "maplibre-gl";
import type { BaseLayer } from "./layers";
import * as M from "maplibre-gl";

export class PreviewLayer implements BaseLayer {

    private map: M.Map;

    spec: StyleSpecification;
    listeners: Record<string, { onMouseUp?: (e: MapMouseEvent) => void; onMouseDown?: (e: MapMouseEvent) => void; onEnter?: (e: MapMouseEvent) => void; onLeave?: (e: MapMouseEvent) => void; onMouseMove?: (e: MapMouseEvent) => void; }> = {
        "preview": {
            onEnter: () => this.map!.getCanvas().style.cursor = "pointer",
            onLeave: () => this.map!.getCanvas().style.cursor = ""
        },
        "preview-start-points": {
            onEnter: () => this.map!.getCanvas().style.cursor = "pointer",
            onLeave: () => this.map!.getCanvas().style.cursor = ""
        }
    };

    constructor(map: M.Map, geojson: GeoJSON.FeatureCollection, options?: { showStartMarker?: boolean, listeners?: Record<string, { onMouseUp?: (e: MapMouseEvent) => void; onMouseDown?: (e: MapMouseEvent) => void; onEnter?: (e: MapMouseEvent) => void; onLeave?: (e: MapMouseEvent) => void; onMouseMove?: (e: MapMouseEvent) => void; }> }) {

        this.map = map;
        const listeners = options?.listeners;
        this.listeners = {
            "preview": { ...this.listeners["preview"], ...listeners?.["preview"] },
            "preview-start-points": { ...this.listeners["preview-start-points"], ...listeners?.["preview-start-points"] }
        }

        const startPoints: GeoJSON.FeatureCollection = {
            type: "FeatureCollection",
            features: geojson.features.flatMap((f, i): GeoJSON.Feature<GeoJSON.Point>[] => {
                const start = f.geometry.type === "MultiLineString" ? f.geometry.coordinates[0]?.[0]
                    : f.geometry.type === "LineString" ? f.geometry.coordinates[0] : undefined;
                if (!start) return [];
                return [{
                    type: "Feature",
                    properties: { ...f.properties, id: i },
                    geometry: { type: "Point", coordinates: start }
                }];
            })
        };

        this.spec = {
            version: 8,
            name: "preview",
            glyphs: "https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf",
            sources: {
                "preview": {
                    type: "geojson",
                    data: geojson,
                },
                "preview-start-points": {
                    type: "geojson",
                    data: startPoints,
                }
            },
            layers: [
                {
                    id: "preview",
                    type: "line",
                    source: "preview",
                    paint: {
                        "line-color": ["get", "color"],
                        "line-width": 5,
                    },
                },
                {
                    // Category marker images are registered by the map before it adds this layer.
                    id: "preview-start-points",
                    type: "symbol",
                    source: "preview-start-points",
                    filter: ["literal", options?.showStartMarker ?? false],
                    layout: {
                        "icon-image": ["get", "marker_icon"],
                        "icon-allow-overlap": true,
                        "icon-ignore-placement": true,
                    },
                },
                {
                    id: "preview-direction-carets",
                    type: "symbol",
                    source: "preview",
                    layout: {
                        "symbol-placement": "line",
                        "symbol-spacing": [
                            "interpolate",
                            ["exponential", 1.5],
                            ["zoom"],
                            0,
                            80,
                            18,
                            200,
                        ],
                        "icon-image": "direction-caret",
                        "icon-size": [
                            "interpolate",
                            ["exponential", 1.5],
                            ["zoom"],
                            0,
                            0.5,
                            18,
                            0.8,
                        ],
                    },
                }
            ]

        };
    }
}
