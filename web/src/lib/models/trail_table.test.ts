import { afterEach, expect, it, vi } from "vitest";
import { layoutKey, readWidths, renderedWidths, saveWidths, trailColumns } from "./trail_table";

afterEach(() => vi.unstubAllGlobals());

it("keeps the name preference when a narrow viewport caps its rendered width", () => {
    const widths = { name: 490, distance: 217 };
    expect(renderedWidths(widths, 320).slice(0, 2)).toEqual([144, 217]);
    expect(renderedWidths(widths, 1400).slice(0, 2)).toEqual([490, 217]);
    expect(renderedWidths(widths, 1600).slice(0, 2)).toEqual([527, 217]);
    expect(renderedWidths(widths, 2200).slice(0, 2)).toEqual([1127, 217]);
    expect(widths.name).toBe(490);
});

it("persists the versioned layout separately for guests and each account", () => {
    const storage = new Map<string, string>();
    vi.stubGlobal("localStorage", { getItem: storage.get.bind(storage), setItem: storage.set.bind(storage) });
    saveWidths(layoutKey("a"), { name: 300 });
    saveWidths(layoutKey(), { duration: 130 });
    expect(readWidths(layoutKey("a"))).toEqual({ name: 300 });
    expect(readWidths(layoutKey("b"))).toEqual({});
    expect(readWidths(layoutKey())).toEqual({ duration: 130 });
    expect(JSON.parse(storage.get(layoutKey("a"))!)).toEqual({
        version: 1,
        columns: trailColumns.map(({ id }) => ({ id, visible: true, ...(id === "name" && { width: 300 }) })),
    });
});

it("ignores invalid storage and limits saved widths", () => {
    const getItem = vi.fn();
    vi.stubGlobal("localStorage", { getItem });
    for (const raw of ["{", "null", '{"version":2,"columns":[{"id":"name","width":234}]}']) {
        getItem.mockReturnValue(raw);
        expect(readWidths("test")).toEqual({});
    }
    getItem.mockReturnValue(JSON.stringify({ version: 1, columns: [
        null, { id: "removed", width: 123 }, { id: "duration", width: "100" },
        { id: "distance", width: 1 }, { id: "name", width: 9999 },
    ] }));
    expect(readWidths("test")).toEqual({ distance: 96, name: 640 });
    getItem.mockImplementation(() => { throw Error("blocked"); });
    expect(readWidths("test")).toEqual({});
    expect(() => saveWidths("test", {})).not.toThrow();
});
