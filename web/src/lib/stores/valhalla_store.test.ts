import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import GPX from "#lib/models/gpx/gpx.ts";
import { calculateRouteBetween, clearRoute, clearUndoRedoStack, deleteFromRoute, insertIntoRoute, normalizeRouteTime, PLANNED_ROUTE_START, redo, rememberMovingDuration, reverseRoute, setRoute, undo, valhallaStore, wrapLongitude } from "./valhalla_store.svelte";

/**
 * `features` is a cache refreshed by `getTotals()`, while `flatten()` reads the
 * live geometry. Crop interpolation indexes `features.cumulativeDistance`
 * against `flatten()`, so the two drifting apart silently places crop pins on
 * the wrong points.
 *
 * `deleteFromRoute` used to recompute the snapshot's features from
 * `valhallaStore.route` — the object it had NOT just spliced — which is exactly
 * how that drift was introduced.
 */
describe("deleteFromRoute — features stay consistent with the mutated route", () => {
  beforeEach(() => {
    setRoute(GPX.parse(gpxXml([segmentXml(47.0), segmentXml(47.01), segmentXml(47.02)])));
  });

  it("keeps cumulativeDistance index-aligned with the remaining points", () => {
    deleteFromRoute(1);

    expect(valhallaStore.route.features.cumulativeDistance.length).toBe(
      valhallaStore.route.flatten().length,
    );
  });

  it("shrinks the reported distance after a segment is removed", () => {
    const before = valhallaStore.route.features.distance ?? 0;
    expect(before).toBeGreaterThan(0);

    deleteFromRoute(1);

    // Stale-cache symptom: the pre-splice total survived the delete unchanged.
    expect(valhallaStore.route.features.distance ?? 0).toBeLessThan(before);
  });
});

describe("rememberMovingDuration", () => {
  beforeEach(() => {
    clearUndoRedoStack();
    setRoute(GPX.parse(gpxXml([segmentXml(47.0), segmentXml(47.01)])));
  });

  it("hands the value back when the edit is undone", () => {
    reverseRoute();
    rememberMovingDuration(5000);

    expect(undo()?.movingDurationBefore).toBe(5000);
  });

  it("keeps the first value through undo and redo", () => {
    reverseRoute();
    rememberMovingDuration(5000);
    undo();
    redo();
    rememberMovingDuration(0);

    expect(undo()?.movingDurationBefore).toBe(5000);
  });

  it("gives each edit the value from before it", () => {
    reverseRoute();
    rememberMovingDuration(5000);
    reverseRoute();
    rememberMovingDuration(0);

    expect(undo()?.movingDurationBefore).toBe(0);
    expect(undo()?.movingDurationBefore).toBe(5000);
  });

  it("does nothing without an edit", () => {
    rememberMovingDuration(5000);

    expect(valhallaStore.undoStack).toHaveLength(0);
  });
});

function segmentXml(baseLat: number): string {
  const trkpts = Array.from({ length: 4 }, (_, i) =>
    `<trkpt lat="${baseLat + i * 0.001}" lon="11.0"><ele>${1000 + i * 5}</ele></trkpt>`,
  );
  return `<trkseg>${trkpts.join("")}</trkseg>`;
}

function gpxXml(trksegElements: string[]): string {
  return `<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="wanderer-test" xmlns="http://www.topografix.com/GPX/1/1">
  <trk>
    ${trksegElements.join("\n    ")}
  </trk>
</gpx>`;
}

describe("longitudes from a repeated copy of the world map", () => {
  afterEach(() => vi.restoreAllMocks());

  it("wraps a longitude into [-180, 180)", () => {
    expect(wrapLongitude(11.4)).toBeCloseTo(11.4);
    expect(wrapLongitude(371.4)).toBeCloseTo(11.4);
    expect(wrapLongitude(-348.6)).toBeCloseTo(11.4);
    expect(wrapLongitude(190)).toBeCloseTo(-170);
    expect(wrapLongitude(-180)).toBe(-180);
  });

  it("times a drawn route from the fixed start, keeping its duration", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async (url) => {
      if (String(url).endsWith("/route")) {
        return Response.json({ trip: { legs: [{ shape: "_c`|@_c`|@_c`|@_c`|@" }], summary: { time: 60 } } });
      }
      return Response.json({ height: [500, 510] });
    });
    const options = { autoRouting: true, modeOfTransport: "pedestrian", pedestrianOptions: {} } as never;
    clearRoute();

    await insertIntoRoute(await calculateRouteBetween(47.1, 11.4, 47.2, 11.5, options));
    await insertIntoRoute(await calculateRouteBetween(47.2, 11.5, 47.3, 11.6, options));
    normalizeRouteTime();

    const times = valhallaStore.route.flatten().map((p) => p.time!.getTime() - PLANNED_ROUTE_START);
    expect(times).toEqual([0, 30_000, 30_000, 60_000]);
  });

  it("keeps the times running forwards when a reversed route is extended", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async (url) => {
      if (String(url).endsWith("/route")) {
        return Response.json({ trip: { legs: [{ shape: "_c`|@_c`|@_c`|@_c`|@" }], summary: { time: 60 } } });
      }
      return Response.json({ height: [500, 510] });
    });
    const options = { autoRouting: true, modeOfTransport: "pedestrian", pedestrianOptions: {} } as never;
    clearRoute();

    await insertIntoRoute(await calculateRouteBetween(47.1, 11.4, 47.2, 11.5, options));
    await insertIntoRoute(await calculateRouteBetween(47.2, 11.5, 47.3, 11.6, options));
    normalizeRouteTime();
    reverseRoute();
    await insertIntoRoute(await calculateRouteBetween(47.1, 11.4, 47.0, 11.3, options));
    normalizeRouteTime();

    const times = valhallaStore.route.flatten().map((p) => p.time!.getTime() - PLANNED_ROUTE_START);
    expect(times).toEqual([0, 30_000, 30_000, 60_000, 60_000, 90_000]);
    expect(valhallaStore.route.getTotals().duration).toBe(90_000);

    reverseRoute();
    expect(Math.min(...valhallaStore.route.flatten().map((p) => p.time!.getTime()))).toBe(PLANNED_ROUTE_START);
  });

  it("routes between wrapped points", async () => {
    const fetchSpy = vi.spyOn(globalThis, "fetch").mockImplementation(async (url) => {
      if (String(url).endsWith("/route")) {
        return Response.json({ trip: { legs: [{ shape: "_c`|@_c`|@" }], summary: { time: 60 } } });
      }
      return Response.json({ height: [500] });
    });

    await calculateRouteBetween(47.1, 371.4, 47.2, 371.5, {
      autoRouting: true,
      modeOfTransport: "pedestrian",
      pedestrianOptions: {},
    } as never);

    const route = JSON.parse(String(fetchSpy.mock.calls[0][1]?.body));
    expect(route.locations.map((l: { lon: number }) => l.lon)).toEqual([
      expect.closeTo(11.4, 9),
      expect.closeTo(11.5, 9),
    ]);
  });
});
