import * as M from "maplibre-gl";
import { afterEach, expect, it, vi } from "vitest";
import { defaultMapState, pois, type MapState } from "./layers";
import { OverpassLayer } from "./overpass-layer";

afterEach(() => {
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
});

// Enables the given POI queries, fetches one empty tile and returns the images
// the layer registered on the map, keyed by name, as the SVG text they load.
async function loadIconsFor(queries: string[]) {
    const sources = new WeakMap<HTMLImageElement, string>();
    const icons = new Map<string, string>();
    const map = {
        getZoom: () => 14,
        hasImage: (name: string) => icons.has(name),
        addImage: (name: string, image: HTMLImageElement) => icons.set(name, sources.get(image)!),
        setFilter: vi.fn(),
    };
    vi.stubGlobal("fetch", vi.fn(async () => Response.json({ elements: [] })));
    // jsdom does not decode images, so finish the load as soon as a source is set.
    vi.spyOn(HTMLImageElement.prototype, "src", "set").mockImplementation(function (this: HTMLImageElement, src: string) {
        sources.set(this, decodeURIComponent(src.replace("data:image/svg+xml,", "")));
        this.onload?.(new Event("load"));
    });

    const state: MapState = { ...defaultMapState, pois: { hiking: Object.fromEntries(queries.map((q) => [q, true])) } };
    const layer = new OverpassLayer(map as unknown as M.Map);
    await layer.updateLayerIfNeeded(state, new M.LngLatBounds([7, 46], [7.05, 46.05]));

    return { icons, map };
}

it("loads the mountain pass icon and the icons enabled after it", async () => {
    const { icons, map } = await loadIconsFor(["mountain-pass", "summit"]);

    expect([...icons.keys()]).toEqual(["overpass-mountain-pass", "overpass-summit"]);
    expect(map.setFilter).toHaveBeenCalledWith("overpass", ["in", "query", "mountain-pass", "summit"]);
});

it("builds a well-formed SVG image for every POI icon", async () => {
    const { icons } = await loadIconsFor(Object.keys(pois));

    expect([...icons.keys()]).toEqual(Object.keys(pois).map((q) => `overpass-${q}`));
    for (const [name, svg] of icons) {
        const doc = new DOMParser().parseFromString(svg, "image/svg+xml");
        expect(doc.querySelector("parsererror")?.textContent, name).toBeUndefined();
        expect(doc.documentElement.querySelector("path"), name).not.toBeNull();
    }
});
