import type { LineString, MultiLineString } from "geojson";
import { describe, expect, it } from "vitest";
import { highContrastGradeColors, prepareProfileData, profileGradeStops } from "./profile-data";

describe("shared elevation profile data", () => {
    it("preserves #1572's distances, range and exact high-contrast stops", () => {
        const coordinates = [140, 160, 180, 310, 440, 570, 700, 700, 620, 575, 505, 435]
            .map((elevation, i) => [8 + i / 250, 47 + i / 500, elevation]);
        const gpx: MultiLineString = { type: "MultiLineString", coordinates: [coordinates.slice(0, 6), coordinates.slice(6)] };
        const metric = prepareProfileData(gpx);
        const imperial = prepareProfileData(gpx, "imperial");
        expect(metric.elevationDomain).toEqual([84, 756]);
        expect(metric.distances.at(-1)).toBeCloseTo(4.136847236691941, 10);
        expect(imperial.elevationDomain[0]).toBeCloseTo(84 * 3.28084, 10);
        expect(imperial.elevationDomain[1]).toBeCloseTo(756 * 3.28084, 10);
        expect(imperial.distances.at(-1)).toBeCloseTo(metric.distanceMeters.at(-1)! * 0.000621371, 10);
        expect(metric.grade).toEqual(imperial.grade);

        const stops = profileGradeStops(metric.grade, metric.distanceMeters, highContrastGradeColors);
        expect(stops.map(([, color]) => color)).toEqual([
            "#0d0887", "#6300a7", "#838812", "#b36732", "#bc5b49", "#0d0887",
        ]);
        [0, 0, 0.2727538386138393, 0.6363946307015648, 0.8182017433715378, 1].forEach((offset, i) => {
            expect(stops[i][0]).toBeCloseTo(offset, 10);
        });
    });

    it("uses the original weighted smoothing window and pads the smoothed extrema", () => {
        const path: LineString = {
            type: "LineString",
            coordinates: Array.from({ length: 101 }, (_, i) => [i / 10000, 47, i * 3]),
        };
        const profile = prepareProfileData(path);
        expect(profile.elevated.slice(0, 2).map((p) => p[2])).toEqual([2, 4]);
        expect(profile.elevationDomain[0]).toBeCloseTo(2 - (299 - 2) * 0.1);
        expect(profile.elevationDomain[1]).toBeCloseTo(299 + (299 - 2) * 0.1);
    });

    it("does not deduplicate real coincident stops or emit NaN on an empty distance range", () => {
        const palette = highContrastGradeColors;
        expect(profileGradeStops([0, 5, 27.5, 0], [0, 10, 10, 20], palette)).toEqual([
            [0, palette[0]], [0.5, palette[2]], [0.5, palette[11]], [1, palette[0]],
        ]);
        expect(profileGradeStops([1, 50], [0, 0], palette)).toEqual([[0, palette[0]]]);
    });
});
