export const PRINT_PROFILE_BUCKET_BUDGET = 4096;

export interface PrintProfilePoint {
    distance: number;
    elevation: number;
}

export interface PrintProfileProjection {
    x: (distance: number) => number;
    y: (elevation: number) => number;
}

type PrintProfileReduction<T> =
    | { kind: "unchanged" | "reduced"; points: T[] }
    | { kind: "not-applicable"; reason: "distance-domain" | "sample" | "projection" };

/**
 * Select rows for the print SVG only. `distanceMeters` is the aligned,
 * unconverted cumulative distance. The projection must be the fixed linear
 * plot scales used by LayerChart, since D3 ignores coincident projected pairs.
 *
 * Reserve a slot for the closed endpoint: B slots cover B-1 widths over the
 * finite samples' span. Start each bucket at its first row and end it before
 * the next row one width away. This also puts every long gap across buckets,
 * so its endpoints already survive. Keeping each bucket's first/last/extrema
 * and up to two tangent neighbors per gap gives a cap of 4B + 2(B-1).
 */
export function reduceDensePrintProfile<T extends PrintProfilePoint>(
    points: T[],
    distanceMeters: readonly number[],
    projection: PrintProfileProjection,
    bucketBudget = PRINT_PROFILE_BUCKET_BUDGET,
): PrintProfileReduction<T> {
    if (!Number.isSafeInteger(bucketBudget) || bucketBudget < 2) {
        throw new RangeError("Print profile bucket budget must be an integer of at least 2");
    }

    const start = distanceMeters[0];
    const span = distanceMeters.at(-1)! - start;
    const dense = points.length > 4 * bucketBudget;
    const width = span / (bucketBudget - 1);
    // A normal dense bucket width keeps the spacing argument valid in floating point.
    if (distanceMeters.length !== points.length || !(start >= 0) ||
        !Number.isFinite(span) || !(span > 0) || (dense && width < 2 ** -1022)) {
        return { kind: "not-applicable", reason: "distance-domain" };
    }

    const keep = dense ? new Uint8Array(points.length) : undefined;
    let first = 0;
    let min = 0;
    let max = 0;

    let previousX = NaN;
    let previousY = NaN;
    let beforeRun = -1;
    let keepAfterRun = false;
    let firstX = NaN;
    let minDx = Infinity;
    let minY = Infinity;
    let maxY = -Infinity;

    for (let i = 0; i < points.length; i++) {
        const point = points[i];
        const meters = distanceMeters[i];
        if (!point || !Number.isFinite(meters) || !Number.isFinite(point.distance) ||
            !Number.isFinite(point.elevation) || point.distance < 0 ||
            (i > 0 && (meters < distanceMeters[i - 1] || point.distance < points[i - 1].distance))) {
            return { kind: "not-applicable", reason: "sample" };
        }

        const x = projection.x(point.distance);
        const y = projection.y(point.elevation);
        if (!Number.isFinite(x) || !Number.isFinite(y) || x < previousX) {
            return { kind: "not-applicable", reason: "projection" };
        }
        if (i === 0) firstX = x;
        if (x > previousX) minDx = Math.min(minDx, x - previousX);
        minY = Math.min(minY, y);
        maxY = Math.max(maxY, y);

        if (keep) {
            const wideGap = i > 0 && meters - distanceMeters[i - 1] >= width;
            if (wideGap && x === previousX) {
                return { kind: "not-applicable", reason: "projection" };
            }
            if (x !== previousX || y !== previousY) {
                // Retain one row from each actual neighboring run. The
                // immediate raw neighbor may coincide with the gap endpoint.
                if (keepAfterRun) keep[i] = 1;
                if (wideGap && beforeRun >= 0) keep[beforeRun] = 1;
                keepAfterRun = wideGap;
                beforeRun = i - 1;
            }

            if (meters - distanceMeters[first] >= width) {
                keep[first] = keep[min] = keep[max] = keep[i - 1] = 1;
                first = min = max = i;
            } else {
                if (point.elevation < points[min].elevation) min = i;
                if (point.elevation > points[max].elevation) max = i;
            }
        }
        previousX = x;
        previousY = y;
    }

    // Avoid D3 slope overflow; repeated x itself is supported. Any positive
    // step after selection is at least as large as the original minimum.
    const xSpan = previousX - firstX;
    const slopeBound = (maxY - minY) / minDx;
    if (!(xSpan > 0) || !Number.isFinite(slopeBound * 4 * Math.max(1, xSpan))) {
        return { kind: "not-applicable", reason: "projection" };
    }

    if (!keep) return { kind: "unchanged", points };
    keep[first] = keep[min] = keep[max] = keep[points.length - 1] = 1;
    const reduced = points.filter((_, i) => keep[i] === 1);
    if (reduced.length > 6 * bucketBudget - 2) {
        return { kind: "not-applicable", reason: "distance-domain" };
    }
    return reduced.length < points.length ? { kind: "reduced", points: reduced } : { kind: "unchanged", points };
}
