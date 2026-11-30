import type {
    Feature,
    FeatureCollection,
    GeoJsonObject,
    GeometryObject,
    LineString,
    MultiLineString,
    Position,
} from "geojson";
import { haversineCumulatedDistanceWgs84, smoothElevations } from "./tools";

export type ProfileUnit = "metric" | "imperial";

const FEET_PER_METER = 3.28084;
const MILES_PER_METER = 0.000621371;

function extractLineStrings(geoJson: GeoJsonObject) {
    const lineStrings: Array<LineString | MultiLineString> = [];
    const times: Date[] = [];
    // GPX points without a time become null, which `new Date` reads as 1970.
    let timesComplete = true;

    function extractFromGeometry(geometry: GeometryObject) {
        if (geometry.type === "LineString" || geometry.type === "MultiLineString") {
            lineStrings.push(geometry);
        }
    }

    function extractFromFeature(feature: Feature) {
        if (feature.geometry) {
            extractFromGeometry(feature.geometry);
        }
        const coordinateTimes = feature.properties?.coordinateProperties?.times;
        if (coordinateTimes) {
            times.push(...coordinateTimes.map((t: string) => new Date(t)));
            timesComplete &&= coordinateTimes.every((t: string | null) => !!t);
        }
    }

    function extractFromFeatureCollection(collection: FeatureCollection) {
        for (const feature of collection.features) {
            if (feature.type === "Feature") {
                extractFromFeature(feature);
            } else if (feature.type === "FeatureCollection") {
                extractFromFeatureCollection(feature as unknown as FeatureCollection);
            }
        }
    }

    if (geoJson.type === "Feature") {
        extractFromFeature(geoJson as Feature);
    } else if (geoJson.type === "FeatureCollection") {
        extractFromFeatureCollection(geoJson as FeatureCollection);
    } else {
        extractFromGeometry(geoJson as GeometryObject);
    }

    return { lineStrings, times, timesComplete };
}

/** The same smoothed samples and domains for the interactive and print renderers. */
export function prepareProfileData(data: GeoJsonObject, unit: ProfileUnit = "metric") {
    const { lineStrings, times, timesComplete } = extractLineStrings(data);
    const positions: Position[] = lineStrings.flatMap((line) =>
        line.type === "LineString" ? line.coordinates : line.coordinates.flat(),
    );
    const windowSize = Math.min(25, Math.ceil(positions.length / 100));
    const elevated = smoothElevations(positions, windowSize);
    const distanceMeters = haversineCumulatedDistanceWgs84(elevated);

    const imperial = unit === "imperial";
    const distances = distanceMeters.map((d) => imperial ? d * MILES_PER_METER : d / 1000);
    const adjusted = imperial
        ? elevated.map(([lon, lat, elevation]) => [lon, lat, elevation * FEET_PER_METER])
        : elevated;

    let minElevation = Infinity;
    let maxElevation = -Infinity;
    for (const [, , elevation] of adjusted) {
        if (elevation < minElevation) minElevation = elevation;
        if (elevation > maxElevation) maxElevation = elevation;
    }
    const elevationPadding = (maxElevation - minElevation) * 0.1;
    const elevationDomain: [number, number] = [minElevation - elevationPadding, maxElevation + elevationPadding];

    const grade: number[] = [];
    const gradeSegments: { start: number; end: number }[] = [];
    const minSegmentDistance = (distanceMeters.at(-1) ?? 1000) / 100;
    let start = 0;
    for (let end = 2; end < elevated.length; end++) {
        const distance = distanceMeters[end] - distanceMeters[start];
        if (distance >= minSegmentDistance || end === elevated.length - 1) {
            const gradePercent = ((elevated[end][2] - elevated[start][2]) / distance) * 100;
            gradeSegments.push({ start, end });
            for (let i = start; i <= end; i++) grade.push(gradePercent);
            start = end + 1;
        }
    }
    grade.push(grade.at(-1) ?? 0);

    return { elevated, adjusted, distanceMeters, distances, elevationDomain, grade, gradeSegments, times, timesComplete };
}

// Slope hues from #1572, with at least 3:1 contrast against white and the print fill.
export const highContrastGradeColors = [
    "#0d0887", "#3e049c", "#6300a7", "#8606a6", "#a62098", "#c03a83",
    "#c24c64", "#bc5b49", "#b36732", "#a67221", "#977e16", "#838812",
];

/** Preserve the original stops, including coincident offsets (hard color transitions). */
export function profileGradeStops(grade: number[], distanceMeters: number[], colors: string[]) {
    const stops: [number, string][] = [[0, colors[0]]];
    const distance = distanceMeters.at(-1) ?? 0;
    let previousColor = colors[0];
    if (distance > 0) {
        for (let i = 0; i < distanceMeters.length; i++) {
            const bin = ~~(Math.abs(grade[i]) / 2.5);
            const color = colors[bin < 1 ? 0 : bin > 10 ? 11 : bin];
            if (color !== previousColor) {
                stops.push([distanceMeters[i] / distance, color]);
                previousColor = color;
            }
        }
    }
    return stops;
}

export function profileTickValue(value: number) {
    return ~~(value * 100) / 100;
}
