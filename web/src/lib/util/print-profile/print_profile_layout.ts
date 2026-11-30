import {
    highContrastGradeColors,
    prepareProfileData,
    profileGradeStops,
    type ProfileUnit,
} from "#lib/vendor/maplibre-elevation-profile/profile-data.ts";
import { scaleLinear } from "d3-scale";
import type { GeoJsonObject } from "geojson";
import { createChartScale } from "layerchart/utils/chart";
import { reduceDensePrintProfile, type PrintProfilePoint } from "./dense_print_profile.ts";

export const printProfileHeight = 150;
export const printProfilePadding = { left: 16, right: 10, top: 30, bottom: 35.4 };
export const printPlotHeight = printProfileHeight - printProfilePadding.bottom - printProfilePadding.top;
export const printProfileLinearScale = scaleLinear();

type ProfileAxes = {
    xDomain: [number, number];
    yDomain: [number, number];
    stops: [number, string][];
};
type PreparedProfile = ProfileAxes & { points: PrintProfilePoint[]; distanceMeters: number[] };
export type PrintProfileLayout = ProfileAxes & { width: number; plotWidth: number; printPoints: PrintProfilePoint[] };
type PrintProfileResult<T> = { kind: "pending" | "none" | "invalid" } | { kind: "ready"; profile: T };

/** Keep the shared data/domains/stops; apply spanGaps only to the print marks. */
export function preparePrintProfile(data: GeoJsonObject | null | undefined, unit: ProfileUnit): PrintProfileResult<PreparedProfile> {
    // null means the map has not yet reported its active GPX; undefined means it has none.
    if (data === null) return { kind: "pending" };
    if (!data) return { kind: "none" };

    const { adjusted, distanceMeters, distances, elevationDomain: yDomain, grade } = prepareProfileData(data, unit);
    if (!distances.length) return { kind: "none" };

    const points: PrintProfilePoint[] = [];
    let keptMeters: number[] | undefined;
    let previousDistance = 0;
    let previousMeters = 0;
    for (let i = 0; i < distances.length; i++) {
        const distance = distances[i];
        const meters = distanceMeters[i];
        const elevation = adjusted[i][2];
        // A bad distance isn't an elevation gap. Check even rows which won't be drawn.
        if (!Number.isFinite(distance) || distance < previousDistance ||
            !Number.isFinite(meters) || meters < previousMeters) {
            return { kind: "invalid" };
        }
        previousDistance = distance;
        previousMeters = meters;
        if (!Number.isFinite(elevation)) {
            keptMeters ??= distanceMeters.slice(0, i);
            continue;
        }
        points.push({ distance, elevation });
        keptMeters?.push(meters);
    }

    if (previousMeters === 0) return { kind: "none" };
    const elevationSpan = yDomain[1] - yDomain[0];
    if (points.length < 2 || points[0].distance >= points.at(-1)!.distance ||
        !Number.isFinite(elevationSpan) || elevationSpan < 0) {
        return { kind: "invalid" };
    }

    return {
        kind: "ready",
        profile: {
            points,
            distanceMeters: keptMeters ?? distanceMeters,
            xDomain: [0, previousDistance],
            yDomain,
            stops: profileGradeStops(grade, distanceMeters, highContrastGradeColors),
        },
    };
}

export function createPrintProfileProjection(plotWidth: number, xDomain: number[], yDomain: number[]) {
    const common = {
        scale: printProfileLinearScale,
        width: plotWidth,
        height: printPlotHeight,
        padding: undefined,
        range: undefined,
        nice: false,
        percentRange: false,
        extents: {},
    };
    return {
        x: createChartScale("x", { ...common, domain: xDomain, reverse: false }),
        y: createChartScale("y", { ...common, domain: yDomain, reverse: true }),
    };
}

export function layoutPrintProfile(prepared: PrintProfileResult<PreparedProfile>, width: number | undefined): PrintProfileResult<PrintProfileLayout> {
    if (prepared.kind !== "ready") return prepared;
    if (width === undefined) return { kind: "pending" };
    // Match ChartCore's box arithmetic and use its public scale factory.
    const plotWidth = width - printProfilePadding.right - printProfilePadding.left;
    if (!Number.isFinite(width) || plotWidth <= 0) return { kind: "invalid" };

    const { points, distanceMeters, xDomain, yDomain, stops } = prepared.profile;
    const reduction = reduceDensePrintProfile(points, distanceMeters, createPrintProfileProjection(plotWidth, xDomain, yDomain));
    if (reduction.kind === "not-applicable") return { kind: "invalid" };
    return { kind: "ready", profile: { width, plotWidth, xDomain, yDomain, stops, printPoints: reduction.points } };
}
