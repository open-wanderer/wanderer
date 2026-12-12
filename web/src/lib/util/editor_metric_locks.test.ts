import { existsSync, readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import GPX from "#lib/models/gpx/gpx.ts";
import Track from "#lib/models/gpx/track.ts";
import type { ElevationRecordState } from "#lib/models/elevation.ts";
import type { EditorElevationInput, EditorElevationStage } from "./editor_elevation";
import {
    metricLocks,
    routeMetricFacts,
    type GpxMetricFacts,
    type MetricLocks,
} from "./editor_metric_locks";

const allFalse: MetricLocks = { distance: null, duration: null, elevation_gain: null, elevation_loss: null };
const allTrue: MetricLocks = { distance: "file", duration: "file", elevation_gain: "file", elevation_loss: "file" };

const noChoice = { terrainAvailable: false, stored: null, storedHoldsRoute: false, stage: null };

describe("metricLocks", () => {
    const flags = [false, true];

    it.each(flags.flatMap((hasPoint) => flags.flatMap((hasElevation) => flags.map((hasDuration) => ({ hasPoint, hasElevation, hasDuration })))))(
        "locks nothing without a file: %j",
        (rest) => {
            expect(metricLocks({ hasFile: false, ...rest }, noChoice)).toEqual(allFalse);
        },
    );

    it.each(flags.flatMap((hasElevation) => flags.map((hasDuration) => ({ hasElevation, hasDuration }))))(
        "locks all four for a file without a point: %j",
        (rest) => {
            expect(metricLocks({ hasFile: true, hasPoint: false, ...rest }, noChoice)).toEqual(allTrue);
        },
    );

    it.each<[Partial<GpxMetricFacts>, MetricLocks]>([
        [{ hasElevation: false, hasDuration: false }, { distance: "file", duration: null, elevation_gain: null, elevation_loss: null }],
        [{ hasElevation: true, hasDuration: false }, { distance: "file", duration: null, elevation_gain: "file", elevation_loss: "file" }],
        [{ hasElevation: false, hasDuration: true }, { distance: "file", duration: "file", elevation_gain: null, elevation_loss: null }],
        [{ hasElevation: true, hasDuration: true }, allTrue],
    ])("locks what a measured file determines: %j", (facts, expected) => {
        expect(metricLocks({ hasFile: true, hasPoint: true, hasElevation: false, hasDuration: false, ...facts }, noChoice)).toEqual(expected);
    });
});

describe("metricLocks with an elevation choice", () => {
    const measured: GpxMetricFacts = { hasFile: true, hasPoint: true, hasElevation: false, hasDuration: false };
    const demStage: EditorElevationStage = { source: "dem", restore: { gain: 120, loss: 110 } };
    const fileStage: EditorElevationStage = { source: "file", restore: { gain: 300, loss: 290 } };

    function record(overrides: Partial<ElevationRecordState> = {}): ElevationRecordState {
        return { correctable: true, terrain: false, file_heights: true, ...overrides };
    }

    function input(overrides: Partial<EditorElevationInput> = {}): EditorElevationInput {
        return {
            terrainAvailable: true,
            stored: record(),
            storedHoldsRoute: true,
            hasRoute: true,
            stage: null,
            ...overrides,
        };
    }

    function elevationReasons(elevation: EditorElevationInput, facts: GpxMetricFacts = measured) {
        const locks = metricLocks(facts, elevation);
        expect(locks.elevation_loss).toBe(locks.elevation_gain);
        return locks.elevation_gain;
    }

    const terrain = record({ terrain: true });

    it("locks a stored terrain record that holds the route and has no stage", () => {
        expect(elevationReasons(input({ stored: terrain }))).toBe("terrain");
    });

    it("locks a stored terrain record whose file has no heights", () => {
        expect(elevationReasons(input({ stored: record({ terrain: true, file_heights: false }) }))).toBe("terrain");
    });

    it("locks a stored terrain record that is not correctable", () => {
        expect(elevationReasons(input({ stored: record({ terrain: true, correctable: false }) }))).toBe("terrain");
    });

    it("locks a stored terrain record while terrain data is unavailable", () => {
        expect(elevationReasons(input({ stored: terrain, terrainAvailable: false }))).toBe("terrain");
    });

    it("locks any staged choice, including a staged file choice on a terrain record", () => {
        expect(elevationReasons(input({ stored: terrain, stage: fileStage }))).toBe("staged");
        expect(elevationReasons(input({ stored: terrain, stage: demStage }))).toBe("staged");
        expect(elevationReasons(input({ stage: fileStage }))).toBe("staged");
    });

    it("ends a stored terrain lock while a new file or redrawn route is pending", () => {
        expect(elevationReasons(input({ stored: terrain, storedHoldsRoute: false }), { ...measured, hasElevation: true })).toBe("file");
        expect(elevationReasons(input({ stored: terrain, storedHoldsRoute: false, terrainAvailable: false }))).toBeNull();
    });

    it("locks a pending file without heights while terrain data is available", () => {
        expect(elevationReasons(input({ storedHoldsRoute: false }))).toBe("terrain-on-save");
        expect(elevationReasons(input({ stored: null, storedHoldsRoute: false }))).toBe("terrain-on-save");
        expect(elevationReasons(input({ stored: terrain, storedHoldsRoute: false }))).toBe("terrain-on-save");
    });

    it("leaves a pending file without heights editable while terrain data is unavailable", () => {
        expect(elevationReasons(input({ storedHoldsRoute: false, terrainAvailable: false }))).toBeNull();
    });

    it("leaves gain and loss of the stored file editable, since a save without upload does no lookup", () => {
        expect(elevationReasons(input({ storedHoldsRoute: true }))).toBeNull();
    });

    it("a staged choice wins over the lookup on save", () => {
        expect(elevationReasons(input({ storedHoldsRoute: false, stage: demStage }))).toBe("staged");
    });

    it("locks a staged dem choice on a record that is not terrain", () => {
        expect(elevationReasons(input({ stage: demStage }))).toBe("staged");
    });

    it("locks a staged dem choice on a trail that is not stored yet", () => {
        expect(elevationReasons(input({ stored: null, stage: demStage }))).toBe("staged");
        expect(elevationReasons(input({ stored: null, storedHoldsRoute: false, stage: demStage }))).toBe("staged");
    });

    it("leaves a record that is not terrain editable without a stage", () => {
        expect(elevationReasons(input())).toBeNull();
    });

    it("leaves a trail that is not stored yet editable without a stage", () => {
        expect(elevationReasons(input({ stored: null }))).toBeNull();
    });

    it("staged wins over the file", () => {
        const locks = metricLocks({ ...measured, hasElevation: true }, input({ stage: demStage }));
        expect(locks).toEqual({ distance: "file", duration: null, elevation_gain: "staged", elevation_loss: "staged" });
    });

    it("terrain wins over the file", () => {
        const locks = metricLocks({ ...measured, hasElevation: true }, input({ stored: terrain }));
        expect(locks.elevation_gain).toBe("terrain");
        expect(locks.elevation_loss).toBe("terrain");
    });

    it("never gives distance or duration an elevation reason", () => {
        for (const elevation of [input({ stage: demStage }), input({ stored: terrain }), input({ stage: fileStage })]) {
            expect(metricLocks({ ...measured, hasDuration: true }, elevation)).toMatchObject({ distance: "file", duration: "file" });
            expect(metricLocks({ ...measured, hasFile: false }, elevation)).toMatchObject({ distance: null, duration: null });
        }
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
