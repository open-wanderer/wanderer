import { describe, expect, it } from "vitest";
import { shuffled } from "./array_util";

describe("shuffled", () => {
    it("keeps every item and leaves the input untouched", () => {
        const items = [1, 2, 3, 4, 5];
        const result = shuffled(items);
        expect([...result].sort()).toEqual(items);
        expect(items).toEqual([1, 2, 3, 4, 5]);
    });

    it("orders by the random source", () => {
        expect(shuffled([1, 2, 3], () => 0)).toEqual([2, 3, 1]);
        expect(shuffled([1, 2, 3], () => 0.999)).toEqual([1, 2, 3]);
    });

    it("handles empty input", () => {
        expect(shuffled([])).toEqual([]);
    });
});
