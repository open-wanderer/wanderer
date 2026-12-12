import type GPX from "#lib/models/gpx/gpx.ts";
import type { EditorElevationInput } from "#lib/util/editor_elevation.ts";
import { parseElevation } from "#lib/models/gpx/gpx-metrics-computation.ts";
import { segmentDurationMs } from "#lib/models/gpx/track-segment.ts";

/** What the editor knows about the GPX file that goes along with the trail. */
export type GpxMetricFacts = {
    /** A GPX goes along with the next save or is stored on the trail. */
    hasFile: boolean;
    /** The measured source has at least one point. */
    hasPoint: boolean;
    /** At least half of the points carry a height and the heights are not all equal. */
    hasElevation: boolean;
    /** The measured duration is above 0. */
    hasDuration: boolean;
};

export type LockableMetric = "distance" | "duration" | "elevation_gain" | "elevation_loss";

/**
 * Why a field is read-only: the file measures it, a terrain correction keeps
 * it, a staged choice sets it, or the save looks the heights up in terrain data.
 */
export type MetricLock = "file" | "terrain" | "staged" | "terrain-on-save" | null;

export type MetricLocks = Record<LockableMetric, MetricLock>;

export type MetricElevationInput = Pick<EditorElevationInput, "terrainAvailable" | "stored" | "storedHoldsRoute" | "stage">;

/**
 * The fields whose value the save decides, so typing them would be pointless.
 *
 * The server takes some fields from the GPX file instead of the request.
 * Without a file nothing is measured. A file without any point stores 0 for all
 * four. Otherwise the distance is always measured, gain and loss when the file
 * has elevation, and the duration when it has a measured duration; the other
 * fields keep the value that was sent.
 *
 * Gain and loss can also be decided by the elevation choice. A save that keeps
 * the stored file and stages no choice keeps a terrain correction's gain and
 * loss whatever the client sends, which is why terrain availability and
 * correctability are not read. A staged choice, in either direction, makes the
 * server measure the stored file and overwrite gain and loss.
 *
 * A file that goes along with the save and has points but no heights gets its
 * gain and loss from terrain data when terrain data is available. Only a
 * failed lookup keeps the values that were sent, so typing them is pointless.
 */
export function metricLocks(facts: GpxMetricFacts, elevation: MetricElevationInput): MetricLocks {
    const locks = fileLocks(facts);
    const uploadWithoutHeights =
        facts.hasFile && facts.hasPoint && !facts.hasElevation && !elevation.storedHoldsRoute;
    const elevationLock: MetricLock = elevation.stage
        ? "staged"
        : elevation.stored?.terrain && elevation.storedHoldsRoute
          ? "terrain"
          : uploadWithoutHeights && elevation.terrainAvailable
            ? "terrain-on-save"
            : null;
    if (elevationLock) {
        locks.elevation_gain = elevationLock;
        locks.elevation_loss = elevationLock;
    }
    return locks;
}

function fileLocks(facts: GpxMetricFacts): MetricLocks {
    if (!facts.hasFile) {
        return { distance: null, duration: null, elevation_gain: null, elevation_loss: null };
    }
    if (!facts.hasPoint) {
        return { distance: "file", duration: "file", elevation_gain: "file", elevation_loss: "file" };
    }
    const elevation: MetricLock = facts.hasElevation ? "file" : null;
    return {
        distance: "file",
        duration: facts.hasDuration ? "file" : null,
        elevation_gain: elevation,
        elevation_loss: elevation,
    };
}

/**
 * Reads the point, elevation and duration facts off a route in one pass over
 * its tracks. Route-only files are converted to tracks before they reach the
 * editor, and the server measures only the tracks whenever a track exists.
 */
export function routeMetricFacts(route: GPX): Omit<GpxMetricFacts, "hasFile"> {
    let population = 0;
    let usable = 0;
    let lo = 0;
    let hi = 0;
    let durationMs = 0;

    for (const track of route.trk ?? []) {
        for (const segment of track.trkseg ?? []) {
            durationMs += segmentDurationMs(segment);
            for (const point of segment.trkpt ?? []) {
                population++;
                const ele = parseElevation(point.ele);
                if (ele === undefined) {
                    continue;
                }
                if (usable === 0 || ele < lo) {
                    lo = ele;
                }
                if (usable === 0 || ele > hi) {
                    hi = ele;
                }
                usable++;
            }
        }
    }

    return {
        hasPoint: population > 0,
        hasElevation: usable * 2 >= population && usable > 0 && lo !== hi,
        hasDuration: Math.abs(durationMs) > 0,
    };
}
