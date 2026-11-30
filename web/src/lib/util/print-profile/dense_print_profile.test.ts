import { area, curveMonotoneX, line } from "d3-shape";
import { describe, expect, it } from "vitest";
import { PRINT_PROFILE_BUCKET_BUDGET, reduceDensePrintProfile, type PrintProfilePoint, type PrintProfileProjection } from "./dense_print_profile.ts";
import { createPrintProfileProjection } from "./print_profile_layout.ts";

const plotWidth = 244.453125;
const identity = { x: (x: number) => x, y: (y: number) => y };
const rows = (values: [number, number][]) => values.map(([distance, elevation], id) => ({ distance, elevation, id }));
const distances = (points: PrintProfilePoint[]) => points.map(p => p.distance);
const outline = ({ x, y }: PrintProfileProjection) =>
    line<PrintProfilePoint>().x(d => x(d.distance)).y(d => y(d.elevation)).curve(curveMonotoneX);

// Record one segment before D3 rounds it for SVG serialization.
function gapSegment(points: PrintProfilePoint[], projection: PrintProfileProjection, left: number, right: number) {
    let previous = NaN;
    let segment: number[] | undefined;
    const update = (x: number, y: number, ...controls: number[]) => {
        if (previous === projection.x(left) && x === projection.x(right)) segment = [...controls, x, y];
        previous = x;
    };
    outline(projection).context({
        moveTo: (x: number) => { previous = x; },
        lineTo: update,
        bezierCurveTo: (x1: number, y1: number, x2: number, y2: number, x: number, y: number) => update(x, y, x1, y1, x2, y2),
    } as unknown as CanvasRenderingContext2D)(points);
    expect(segment).toBeDefined();
    return segment;
}

describe("reduceDensePrintProfile", () => {
    it.each([2, 871, 4 * PRINT_PROFILE_BUCKET_BUDGET])("returns the original array at %i rows", length => {
        const points = rows(Array.from({ length }, (_, i) => [i, i % 7 === 0 ? i : 0]));
        Object.freeze(points);
        const result = reduceDensePrintProfile(points, distances(points), identity);
        expect(result.kind).toBe("unchanged");
        if (result.kind !== "not-applicable") expect(result.points).toBe(points);
    });

    it("begins selecting immediately above the threshold", () => {
        const points = rows(Array.from({ length: 4 * PRINT_PROFILE_BUCKET_BUDGET + 1 }, (_, i) => [i, i]));
        const result = reduceDensePrintProfile(points, distances(points), identity);
        expect(result.kind).toBe("reduced");
        if (result.kind !== "reduced") throw new Error(result.kind);
        expect(result.points.at(0)).toBe(points.at(0));
        expect(result.points.at(-1)).toBe(points.at(-1));
    });

    it.each([0, 1e9])("caps exact-width gaps and preserves their neighbors with an initial meter offset of %s", start => {
        const budget = PRINT_PROFILE_BUCKET_BUDGET;
        const points = rows(Array.from({ length: budget }, (_, x) =>
            [0, 0, 0, 1, -3, 3, 0, 2].map(y => [start + x, y] as [number, number])
        ).flat());
        points.forEach(Object.freeze);
        Object.freeze(points);
        const meters = Object.freeze(distances(points));
        const projection = createPrintProfileProjection(plotWidth, [0, meters.at(-1)!], [-5, 5]);
        const result = reduceDensePrintProfile(points, meters, projection);
        if (result.kind !== "reduced") throw new Error(result.kind);
        expect(result.points).toHaveLength(24_574);
        expect(result.points.at(0)).toBe(points.at(0));
        expect(result.points.at(-1)).toBe(points.at(-1));
        expect(result.points.every((p, i) => points[p.id] === p && (i === 0 || p.id > result.points[i - 1].id))).toBe(true);
        expect(result.points.filter(p => p.elevation === -3)).toHaveLength(budget);
        expect(result.points.filter(p => p.elevation === 3)).toHaveLength(budget);
        expect(gapSegment(result.points, projection, start, start + 1)).toEqual(gapSegment(points, projection, start, start + 1));
    });

    it("preserves the exact long cubic with projected duplicate runs on both sides", () => {
        const points = rows([
            [0, 0], [.25, -3], [.5, 4], [1, 1], [2, 2],
            [2, 2 + 2 * Number.EPSILON], [2, 2], [2, 2], [2, 2],
            [17, 8], [17, 8], [17, 8], [17, 8 + 8 * Number.EPSILON],
            [17, 8], [18, 9], [19, 6], [20, 12], [21, 10], [30, 15],
        ]);
        const projection = createPrintProfileProjection(plotWidth, [0, 30], [-5, 30]);
        expect(points[5].elevation).not.toBe(points[4].elevation);
        expect(projection.y(points[5].elevation)).toBe(projection.y(points[4].elevation));
        const result = reduceDensePrintProfile(points, distances(points), projection, 4);
        if (result.kind !== "reduced") throw new Error(result.kind);
        const full = gapSegment(points, projection, 2, 17);
        expect(gapSegment(result.points, projection, 2, 17)).toEqual(full);
        // Picking just the raw neighbors of the gap misses the tangent stencil.
        const rawNeighbors = result.points.filter(p => p.distance !== 1 && p.distance !== 18);
        rawNeighbors.push(points[8], points[11]);
        rawNeighbors.sort((a, b) => a.id - b.id);
        expect(gapSegment(rawNeighbors, projection, 2, 17)).not.toEqual(full);

        const { x, y } = projection;
        const fill = area<PrintProfilePoint>().x(d => x(d.distance)).y0(y(0)).y1(d => y(d.elevation)).curve(curveMonotoneX);
        expect(fill(result.points)?.startsWith(outline(projection)(result.points)!)).toBe(true);
    });

    it.each([false, true])("keeps a gap with a one-sided tangent (has more effective points: %s)", morePoints => {
        const points = rows([
            ...Array.from({ length: 15 }, (): [number, number] => [0, 1]),
            ...Array.from({ length: 15 }, (): [number, number] => [10, 4]),
            ...(morePoints ? [[12, 7], [13, 8], [14, 9]] as [number, number][] : []),
        ]);
        const result = reduceDensePrintProfile(points, distances(points), identity, 3);
        if (result.kind !== "reduced") throw new Error(result.kind);
        expect(gapSegment(result.points, identity, 0, 10)).toEqual(gapSegment(points, identity, 0, 10));
    });

    it("selects a raw extremum even if it projects identically to its neighbors", () => {
        const points = rows(Array.from({ length: 20 }, (_, i) => [i === 19 ? 1 : 0, i === 10 ? 2 + 2 * Number.EPSILON : 2]));
        const projection = createPrintProfileProjection(plotWidth, [0, 1], [-5, 30]);
        expect(projection.y(points[0].elevation)).toBe(projection.y(points[10].elevation));
        const result = reduceDensePrintProfile(points, distances(points), projection, 4);
        if (result.kind !== "reduced") throw new Error(result.kind);
        expect(result.points.some(p => p === points[10])).toBe(true);
        expect(outline(projection)(result.points)).toBe(outline(projection)(points));
    });

    it.each([3, PRINT_PROFILE_BUCKET_BUDGET])("rejects invalid data and projections with a bucket budget of %i", budget => {
        const points = rows(Array.from({ length: 20 }, (_, i) => [i, i]));
        const meters = distances(points);
        expect(reduceDensePrintProfile(points, [], identity, budget)).toMatchObject({ reason: "distance-domain" });
        expect(reduceDensePrintProfile(points, meters.with(-1, Infinity), identity, budget)).toMatchObject({ reason: "distance-domain" });
        expect(reduceDensePrintProfile(points, meters.with(3, 1), identity, budget)).toMatchObject({ reason: "sample" });
        expect(reduceDensePrintProfile(points, meters.with(3, NaN), identity, budget)).toMatchObject({ reason: "sample" });
        expect(reduceDensePrintProfile(points.with(2, { ...points[2], elevation: NaN }), meters, identity, budget))
            .toMatchObject({ reason: "sample" });
        for (const projection of [
            { ...identity, y: () => Infinity },
            { ...identity, x: () => 1 },
            { ...identity, x: (x: number) => -x },
            { ...identity, x: (x: number) => x * Number.MIN_VALUE },
        ]) {
            expect(reduceDensePrintProfile(points, meters, projection, budget)).toMatchObject({ reason: "projection" });
        }
    });

    it("rejects an unsupported subnormal dense meter span", () => {
        const points = rows(Array.from({ length: 20 }, (_, i) => [i, i]));
        const meters = points.map(p => p.distance * Number.MIN_VALUE);
        expect(reduceDensePrintProfile(points, meters, identity, 4)).toEqual({
            kind: "not-applicable", reason: "distance-domain",
        });
    });
});
