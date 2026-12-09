import type GPX from "#lib/models/gpx/gpx.ts";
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

export type MetricLocks = Record<LockableMetric, boolean>;

/**
 * The fields the server takes from the GPX file instead of the request.
 * Without a file nothing is measured. A file without any point stores 0 for all
 * four. Otherwise the distance is always measured, gain and loss when the file
 * has elevation, and the duration when it has a measured duration; the other
 * fields keep the value that was sent.
 */
export function metricLocks(facts: GpxMetricFacts): MetricLocks {
    if (!facts.hasFile) {
        return { distance: false, duration: false, elevation_gain: false, elevation_loss: false };
    }
    if (!facts.hasPoint) {
        return { distance: true, duration: true, elevation_gain: true, elevation_loss: true };
    }
    return {
        distance: true,
        duration: facts.hasDuration,
        elevation_gain: facts.hasElevation,
        elevation_loss: facts.hasElevation,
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
