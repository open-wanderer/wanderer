import { afterEach, expect, it, vi } from "vitest";
import { defaultLayout, layoutKey, normalizeLayout, readLayout, renderedWidths, saveLayout, visibleColumns } from "./trail_table";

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
    const user = defaultLayout();
    user[0].width = 300;
    user[1].visible = false;
    const guest = defaultLayout();
    guest[2].width = 130;
    saveLayout(layoutKey("a"), user);
    saveLayout(layoutKey(), guest);
    expect(readLayout(layoutKey("a"))).toEqual(user);
    expect(readLayout(layoutKey("b"))).toEqual(defaultLayout());
    expect(readLayout(layoutKey())).toEqual(guest);
    expect(JSON.parse(storage.get(layoutKey("a"))!)).toEqual({
        version: 1,
        columns: user,
    });
});

it("ignores invalid storage and limits saved widths", () => {
    const getItem = vi.fn();
    vi.stubGlobal("localStorage", { getItem });
    for (const raw of ["{", "null", '{"version":2,"columns":[{"id":"name","width":234}]}']) {
        getItem.mockReturnValue(raw);
        expect(readLayout("test")).toEqual(defaultLayout());
    }
    getItem.mockReturnValue(JSON.stringify({ version: 1, columns: [
        null, { id: "removed", width: 123 }, { id: "duration", width: "100" },
        { id: "distance", width: 1 }, { id: "name", width: 9999 },
    ] }));
    expect(readLayout("test").slice(0, 3)).toEqual([
        { id: "name", visible: true, width: 640 },
        { id: "duration", visible: true },
        { id: "distance", visible: true, width: 96 },
    ]);
    getItem.mockImplementation(() => { throw Error("blocked"); });
    expect(readLayout("test")).toEqual(defaultLayout());
    expect(() => saveLayout("test", defaultLayout())).not.toThrow();
});

it("keeps the first known occurrence, pins name and appends missing defaults", () => {
    const layout = normalizeLayout({ version: 1, columns: [
        { id: "date", width: 225 }, { id: "removed" }, { id: "name", visible: false },
        { id: "distance", visible: false, width: 190 }, { id: "distance", visible: true },
    ] });
    expect(layout.slice(0, 8).map(item => item.id)).toEqual(["name", "date", "distance", "duration", "difficulty", "elevation_gain", "like_count", "created"]);
    expect(layout[2]).toEqual({ id: "distance", visible: false, width: 190 });
    const columns = visibleColumns(layout);
    expect(columns.map(column => column.id)).toEqual(["name", "date", "duration", "difficulty", "elevation_gain", "like_count", "created"]);
    expect(renderedWidths({ date: 225, distance: 190 }, 800, columns)).toEqual([280, 225, 128, 168, 112, 100, 160]);
    expect(normalizeLayout({ version: 1, columns: [] })).toEqual(defaultLayout());
});

it("adds eight opt-in properties to old layouts and only allows sorting by descent among them", () => {
    const layout = normalizeLayout({ version: 1, columns: defaultLayout().slice(0, 8) });
    expect(layout).toHaveLength(16);
    expect(layout.slice(8).every(entry => !entry.visible)).toBe(true);
    const custom = normalizeLayout({ version: 1, columns: [{ id: "tags", visible: "false" }, { id: "location", visible: true }] });
    expect(visibleColumns(custom).map(c => c.id)).not.toContain("tags");
    expect(visibleColumns(custom)[1].id).toBe("location");
    expect(visibleColumns(layout.map(item => ({ ...item, visible: true }))).slice(8).filter(c => c.sortable).map(c => c.id)).toEqual(["elevation_loss"]);
});
