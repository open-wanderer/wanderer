import { describe, expect, it } from "vitest";
import { printDistanceTicks } from "./print_profile_ticks.ts";

describe("printDistanceTicks", () => {
    const total = 150.271;
    const values = [0, 50, 100, 150];
    const atWidth = (width: number) => printDistanceTicks(values, total, value => value / total * width, "km");

    it("reserves both anchors and hides only conflicting interior labels in the narrow portrait", () => {
        const ticks = atWidth(224.6875);
        expect(ticks.map(({ label }) => label)).toEqual(["0 km", "50 km", undefined, undefined, "150.27 km"]);
        expect(ticks[0]).toEqual({ x: 0, anchor: "start", label: "0 km" });
        expect(ticks.at(-1)).toEqual({ x: 224.6875, anchor: "end", label: "150.27 km" });
        expect(ticks[2].x).toBeCloseTo(149.52153, 5);
    });

    it("restores the regular label at wider formats and keeps the same total", () => {
        expect(atWidth(247).flatMap(({ label }) => label ?? [])).toEqual(["0 km", "50 km", "100 km", "150.27 km"]);
        expect(atWidth(520).flatMap(({ label }) => label ?? [])).toEqual(["0 km", "50 km", "100 km", "150.27 km"]);
    });

    it("reserves the start and preceding visible labels, with no duplicate exact endpoint tick", () => {
        const ticks = printDistanceTicks([0, 1, 5, 6, 9, 11, 12], 12, value => value * 16, "mi");
        expect(ticks.flatMap(({ label }) => label ?? [])).toEqual(["0 mi", "5 mi", "9 mi", "12 mi"]);
        expect(ticks).toHaveLength(7);
        expect(ticks.at(-1)).toEqual({ x: 192, anchor: "end", label: "12 mi" });
    });
});
