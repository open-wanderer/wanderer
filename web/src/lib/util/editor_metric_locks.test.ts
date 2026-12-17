import { existsSync, readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import GPX from "#lib/models/gpx/gpx.ts";
import Track from "#lib/models/gpx/track.ts";
import { metricLocks, routeMetricFacts, type GpxMetricFacts } from "./editor_metric_locks";

const allFalse = { distance: false, duration: false, elevation_gain: false, elevation_loss: false };
const allTrue = { distance: true, duration: true, elevation_gain: true, elevation_loss: true };

describe("metricLocks", () => {
    const flags = [false, true];

    it.each(flags.flatMap((hasPoint) => flags.flatMap((hasElevation) => flags.map((hasDuration) => ({ hasPoint, hasElevation, hasDuration })))))(
        "locks nothing without a file: %j",
        (rest) => {
            expect(metricLocks({ hasFile: false, ...rest })).toEqual(allFalse);
        },
    );

    it.each(flags.flatMap((hasElevation) => flags.map((hasDuration) => ({ hasElevation, hasDuration }))))(
        "locks all four for a file without a point: %j",
        (rest) => {
            expect(metricLocks({ hasFile: true, hasPoint: false, ...rest })).toEqual(allTrue);
        },
    );

    it.each<[Partial<GpxMetricFacts>, Record<string, boolean>]>([
        [{ hasElevation: false, hasDuration: false }, { distance: true, duration: false, elevation_gain: false, elevation_loss: false }],
        [{ hasElevation: true, hasDuration: false }, { distance: true, duration: false, elevation_gain: true, elevation_loss: true }],
        [{ hasElevation: false, hasDuration: true }, { distance: true, duration: true, elevation_gain: false, elevation_loss: false }],
        [{ hasElevation: true, hasDuration: true }, allTrue],
    ])("locks what a measured file determines: %j", (facts, expected) => {
        expect(metricLocks({ hasFile: true, hasPoint: true, hasElevation: false, hasDuration: false, ...facts })).toEqual(expected);
    });
});

function trkpts(elevations: (string | null)[]): string {
    return elevations
        .map((ele, i) => `<trkpt lat="${(47 + i * 0.001).toFixed(6)}" lon="8"${ele === null ? "/>" : `><ele>${ele}</ele></trkpt>`}`)
        .join("");
}

function track(elevations: (string | null)[]): string {
    return `<trk><trkseg>${trkpts(elevations)}</trkseg></trk>`;
}

function parse(body: string): GPX {
    const gpx = GPX.parse(`<?xml version="1.0"?><gpx version="1.1" creator="t">${body}</gpx>`);
    gpx.convertRoutesToTracks();
    return gpx;
}

function ramp(count: number): string[] {
    return Array.from({ length: count }, (_, i) => String(i * 3));
}

describe("routeMetricFacts elevation", () => {
    const half = (usable: number, total: number): (string | null)[] =>
        Array.from({ length: total }, (_, i) => (i < usable ? String(i) : null));

    it.each<[string, string, boolean]>([
        ["no heights", track(Array(10).fill(null)), false],
        ["499 of 1000 points with a height", track(half(499, 1000)), false],
        ["500 of 1000 points with a height", track(half(500, 1000)), true],
        ["all heights 0", track(["0", "0", "0"]), false],
        ["all heights 1000", track(["1000", "1000", "1000"]), false],
        ["a single point with a height", track(["10"]), false],
        ["a literal 0 counts", track(["0", "5", "0", "5"]), true],
        ["a ramp", track(ramp(20)), true],
        ["text heights", track(Array(5).fill("high")), false],
        [
            "a track without heights next to a route with heights",
            track([null, null, null]) + `<rte><rtept lat="47" lon="8"><ele>1</ele></rtept><rtept lat="47.001" lon="8"><ele>9</ele></rtept></rte>`,
            false,
        ],
        [
            "a track with a ramp next to a route",
            track(ramp(5)) + `<rte><rtept lat="47" lon="8"/><rtept lat="47.001" lon="8"/></rte>`,
            true,
        ],
    ])("%s", (_name, body, expected) => {
        expect(routeMetricFacts(parse(body)).hasElevation).toBe(expected);
    });
});

describe("routeMetricFacts points", () => {
    it("reports no point for the editor's empty route", () => {
        const route = new GPX({});
        route.trk = [new Track({})];
        expect(routeMetricFacts(route)).toEqual({ hasPoint: false, hasElevation: false, hasDuration: false });
    });

    it("reports a point for a track with points", () => {
        expect(routeMetricFacts(parse(track([null, null]))).hasPoint).toBe(true);
    });
});

const corpusRoot = path.resolve(process.cwd(), "..", "fixtures", "gpx-corpus");

const fixturesWithElevation = new Set([
    "03-missing-vs-empty-ele",
    "04-switchback-scramble",
    "05-stationary-noise-returns",
    "06-stationary-ends-mid-swing",
    "07-rolling-terrain",
    "10-realistic-track",
    "17-route-only-promotion",
    "18-mixed-rte-trk",
    "19-descent-out-and-back",
    "20-empty-trk-route-fallback",
    "21-leading-empty-trk",
]);

describe("routeMetricFacts against the corpus", () => {
    const dirs = existsSync(corpusRoot)
        ? readdirSync(corpusRoot, { withFileTypes: true })
            .filter((entry) => entry.isDirectory())
            .map((entry) => entry.name)
            .sort()
        : [];

    it("finds the corpus", () => {
        expect(dirs.length).toBeGreaterThanOrEqual(20);
    });

    it.each(dirs)("%s", (dir) => {
        const input = readFileSync(path.join(corpusRoot, dir, "input.gpx"), "utf8");
        const expected = JSON.parse(readFileSync(path.join(corpusRoot, dir, "expected.json"), "utf8"));
        const gpx = GPX.parse(input);
        gpx.convertRoutesToTracks();

        const facts = routeMetricFacts(gpx);

        expect(facts.hasPoint).toBe(expected.metrics.pointCount > 0);
        expect(facts.hasDuration).toBe(expected.metrics.durationMs > 0);
        expect(facts.hasElevation).toBe(fixturesWithElevation.has(dir));
    });
});
