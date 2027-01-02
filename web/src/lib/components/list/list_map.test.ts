import { expect, it } from "vitest";
import { detailData, overviewData } from "./list_map";
import { mapColor } from "#lib/util/map_color.ts";

const trail = { id: "A", lat: 47, lon: 8, listIds: ["one"], polyline: "???_ibE" };

it("fits the full bounds of capped trails and skips only members without geometry", () => {
    const { data, bounds } = detailData([
        { id: "missing" }, { id: "broken", polyline: "???_", lon: -1, lat: 2 },
        trail, { ...trail, id: "capped", min_lon: 7, min_lat: 46, max_lon: 9, max_lat: 48 },
    ], 1);
    expect(data.features.map(f => [f.properties?.id, f.geometry.type])).toEqual([
        ["broken", "Point"], ["A", "LineString"], ["capped", "Point"],
    ]);
    expect(bounds).toEqual([-1, 0, 9, 48]);
});

it("uses decoded lines or start markers for invalid or missing bounds", () => {
    expect(detailData([], 1).bounds).toBeUndefined();
    expect(detailData([{ ...trail, min_lon: 8, max_lon: 7, min_lat: 46, max_lat: 47 }], 1).bounds)
        .toEqual([0, 0, 1, 0]);
    expect(detailData([trail], 0).bounds).toEqual([8, 47, 8, 47]);
});
const preview = { omittedLists: false, trails: [
    { ...trail, listIds: ["one", "two"] }, { ...trail, id: "B" }, { ...trail, id: "C", listIds: ["two"] },
] };

it("uses the preferred list color for lines and markers when available", () => {
    const { data, colors } = overviewData(preview, 1, ["one", "two"]);
    expect(colors.get("one")).not.toBe(colors.get("two"));
    expect(data.features.map(f => f.properties.color)).toEqual([
        colors.get("one"), colors.get("one"), colors.get("two"),
    ]);
    const filtered = overviewData({ ...preview, trails: [preview.trails[2]] }, 1, ["two"]);
    expect(filtered.colors.get("two")).toBe(colors.get("two"));
    expect(filtered.data.features[0].properties.color).toBe(mapColor("two"));
});

it("uses all ten colors before reusing one, ignoring unmapped cards", () => {
    const ids = Array.from({ length: 21 }, (_, i) => `list-${i}`);
    const trails = ids.map(id => ({ ...trail, id, listIds: [id] }));
    const { colors } = overviewData({ trails, omittedLists: false }, 1, ["empty", ...ids]);
    expect(colors.has("empty")).toBe(false);
    for (const start of [0, 10]) {
        expect(new Set(ids.slice(start, start + 10).map(id => colors.get(id))).size).toBe(10);
    }
    expect(colors.get(ids[20])).toBe(mapColor(ids[20]));
});

it("resolves collisions in card order even when a later page shares the first route", () => {
    // All three IDs prefer the final color, so the next free slot wraps to zero.
    const first = { omittedLists: false, trails: [
        { ...trail, listIds: ["c"] }, { ...trail, id: "B", listIds: ["m"] },
    ] };
    const later = { omittedLists: false, trails: [{ ...trail, listIds: ["c", "w"] }, first.trails[1]] };
    const before = overviewData(first, 1, ["c", "m"]);
    const after = overviewData(later, 1, ["c", "m", "w"]);
    expect([...before.colors.values()]).toEqual([mapColor(9), mapColor(0)]);
    expect([...after.colors.values()]).toEqual([mapColor(9), mapColor(0), mapColor(1)]);
    expect(after.data.features.map(f => f.properties.color)).toEqual([...before.colors.values()]);
    expect(overviewData(first, 1, ["m", "c"]).colors.get("m")).toBe(mapColor("m"));
});

it("uses the first complete list for a shared trail's color", () => {
    const result = overviewData({ omittedLists: false, trails: [
        { ...trail, listIds: ["one", "two"] },
        { ...trail, id: "B", lat: 0, lon: 0, polyline: "" },
    ] }, 1, ["one", "two"]);
    expect(result.colors.has("one")).toBe(false);
    expect(result.data.features[0].properties.color).toBe(mapColor("two"));
});

it.each([0, 1, 2, 3])("applies a global limit of %i after merging memberships", (limit) => {
    const { data, trails } = overviewData(preview, limit, ["one", "two"]);
    expect(trails.get("A")?.listIds).toEqual(["one", "two"]);
    expect(data.features.map(f => f.properties?.id)).toEqual(["A", "B", "C"]);
    expect(data.features.filter(f => f.geometry.type === "LineString")).toHaveLength(limit);
    expect(trail.listIds).toEqual(["one"]);
});

it("accepts the full polyline alphabet and six-group deltas", () => {
    const preview = { omittedLists: false, trails: [{ ...trail, polyline: "??^~____@" }] };
    const { data } = overviewData(preview, 1, ["one"]);
    expect(data.features[0].geometry.type).toBe("LineString");
});

it.each(["???_", "????", "??????", "??A", "??A<", "??A\u007f?", "??A______?"])("falls back to markers for unusable line %s", polyline => {
    const { data } = overviewData({ omittedLists: false, trails: [
        { ...trail, polyline },
        { ...trail, id: "B", listIds: ["other"], lat: 0, lon: 0, polyline: "" },
        { ...trail, id: "C" },
    ] }, 1, ["one", "other"]);
    expect(data.features.map(f => f.geometry)).toEqual([
        { type: "Point", coordinates: [8, 47] },
        { type: "LineString", coordinates: [[0, 0], [1, 0]] },
    ]);
});

it("keeps all 205 trails selectable even with only one line", () => {
    const trails = Array.from({ length: 205 }, (_, i) => ({ ...trail, id: String(i) }));
    const overview = overviewData({ trails, omittedLists: false }, 1, ["one"]);
    expect(overview.data.features).toHaveLength(205);
    expect(overview.data.features[204].geometry.type).toBe("Point");
    expect(overview.trails.get("204")?.listIds).toEqual(["one"]);
    expect(overview.omittedLists).toBe(false);
});

it("removes all click targets of an incomplete list but keeps shared routes", () => {
    const { data, trails, omittedLists } = overviewData({ omittedLists: false, trails: [
        preview.trails[0], preview.trails[1],
        { ...trail, id: "C", listIds: ["two"], lat: 0, lon: 0 },
        { ...trail, id: "D", listIds: ["two"] },
    ] }, 1, ["one", "two"]);
    expect(preview.trails[0].listIds).toEqual(["one", "two"]);
    expect(omittedLists).toBe(true);
    expect(data.features.map(f => f.properties?.id)).toEqual(["A", "B"]);
    expect(trails.get("A")?.listIds).toEqual(["one"]);
    expect(trails.has("D")).toBe(false);
});
