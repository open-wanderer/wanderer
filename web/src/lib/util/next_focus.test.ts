import { describe, expect, it } from "vitest";
import { nextFocusId } from "./next_focus.ts";

describe("nextFocusId", () => {
    it("gives the opener itself while it is still there", () => {
        expect(nextFocusId(["a", "b", "c"], ["a", "b", "c"], "b")).toBe("b");
        expect(nextFocusId(["a", "b", "c"], ["b"], "b")).toBe("b");
    });

    it("gives the first remaining item after the removed opener", () => {
        expect(nextFocusId(["a", "b", "c", "d"], ["a", "c", "d"], "b")).toBe("c");
    });

    it("skips direct neighbours that were removed too", () => {
        expect(nextFocusId(["a", "b", "c", "d", "e"], ["a", "e"], "b")).toBe("e");
        expect(nextFocusId(["a", "b", "c", "d", "e"], ["a", "e"], "c")).toBe("e");
        expect(nextFocusId(["a", "b", "c", "d", "e"], ["a", "e"], "d")).toBe("e");
    });

    it("gives the last remaining item before the opener when none follows", () => {
        expect(nextFocusId(["a", "b", "c", "d"], ["a", "b"], "d")).toBe("b");
        expect(nextFocusId(["a", "b", "c", "d"], ["a", "b"], "c")).toBe("b");
    });

    it("gives null when nothing is left", () => {
        expect(nextFocusId(["a", "b"], [], "a")).toBeNull();
        expect(nextFocusId([], [], "a")).toBeNull();
    });

    it("ignores ids that appear only in the new list", () => {
        expect(nextFocusId(["a", "b", "c"], ["x", "c", "y"], "b")).toBe("c");
        expect(nextFocusId(["a", "b"], ["x", "y"], "b")).toBeNull();
    });

    it("gives null for an opener that was not in the list shown before", () => {
        expect(nextFocusId(["a", "b"], ["a", "b"], "z")).toBe(null);
    });
});
