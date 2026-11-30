import {
    highContrastGradeColors, prepareProfileData, profileGradeStops,
} from "#lib/vendor/maplibre-elevation-profile/profile-data.ts";
import type { LineString } from "geojson";
import { describe, expect, it } from "vitest";
import { createPrintProfileProjection, layoutPrintProfile, preparePrintProfile, printPlotHeight } from "./print_profile_layout.ts";

const width = 270.453125;
const track = (elevations: number[]): LineString => ({
    type: "LineString",
    coordinates: elevations.map((elevation, i) => [8 + i / 500, 47, elevation]),
});

describe("print profile layout", () => {
    it("distinguishes missing GPX and real zero-length tracks from a pending preview", () => {
        expect(layoutPrintProfile(preparePrintProfile(null, "metric"), width)).toEqual({ kind: "pending" });
        expect(layoutPrintProfile(preparePrintProfile(track([100, 200]), "metric"), undefined)).toEqual({ kind: "pending" });
        for (const data of [undefined, track([]), track([100]), {
            type: "LineString" as const, coordinates: [[8, 47, 100], [8, 47, 200]],
        }]) {
            expect(layoutPrintProfile(preparePrintProfile(data, "metric"), width)).toEqual({ kind: "none" });
        }
    });

    it.each(["metric", "imperial"] as const)("skips only bad elevations, retaining the full %s domains and grade stops", unit => {
        const source = track([NaN, 100, 300, NaN, 630, 620, 540, NaN]);
        const full = prepareProfileData(source, unit);
        const data = preparePrintProfile(source, unit);
        if (data.kind !== "ready") throw new Error(data.kind);
        const valid = [1, 2, 4, 5, 6];
        expect(data.profile.distanceMeters).toEqual(valid.map(i => full.distanceMeters[i]));
        expect(data.profile.points).toEqual(valid.map(i => ({ distance: full.distances[i], elevation: full.adjusted[i][2] })));
        expect(data.profile.xDomain).toEqual([0, full.distances.at(-1)]);
        expect(data.profile.yDomain).toEqual(full.elevationDomain);
        expect(data.profile.stops).toEqual(profileGradeStops(full.grade, full.distanceMeters, highContrastGradeColors));
        const placed = layoutPrintProfile(data, width);
        if (placed.kind !== "ready") throw new Error(placed.kind);
        expect(placed.profile.printPoints).toBe(data.profile.points);
        const { x } = createPrintProfileProjection(placed.profile.plotWidth, data.profile.xDomain, data.profile.yDomain);
        expect(x(placed.profile.printPoints[0].distance)).toBeGreaterThan(0);
        expect(x(placed.profile.printPoints.at(-1)!.distance)).toBeLessThan(placed.profile.plotWidth);
        expect(source.coordinates).toEqual(track([NaN, 100, 300, NaN, 630, 620, 540, NaN]).coordinates);
    });

    it("rejects all-bad and insufficient elevations, invalid distances, and invalid plot widths", () => {
        const invalidDistance = track([100, NaN, 300]);
        invalidDistance.coordinates[1][0] = NaN;
        const validRowsAtSameDistance = track([0, 10, NaN]);
        validRowsAtSameDistance.coordinates[1][0] = 8;
        for (const data of [track([NaN, NaN]), track([NaN, 100, NaN]), track([100, Infinity, 300]),
            validRowsAtSameDistance, invalidDistance]) {
            expect(preparePrintProfile(data, "metric")).toEqual({ kind: "invalid" });
        }
        for (const tooNarrow of [0, 26, NaN, Infinity]) {
            expect(layoutPrintProfile(preparePrintProfile(track([100, 200]), "metric"), tooNarrow)).toEqual({ kind: "invalid" });
        }
    });

    it("uses LayerChart's degenerate linear y domain for a flat zero-elevation track", () => {
        const placed = layoutPrintProfile(preparePrintProfile(track([0, 0, 0]), "metric"), width);
        if (placed.kind !== "ready") throw new Error(placed.kind);
        const { xDomain, yDomain, plotWidth, printPoints } = placed.profile;
        expect(yDomain).toEqual([0, 0]);
        expect(printPoints.map(p => p.elevation)).toEqual([0, 0, 0]);
        const projection = createPrintProfileProjection(plotWidth, xDomain, yDomain);
        expect(projection.y(0)).toBe(printPlotHeight);
        expect(projection.x(xDomain[1])).toBe(plotWidth);
    });
});
