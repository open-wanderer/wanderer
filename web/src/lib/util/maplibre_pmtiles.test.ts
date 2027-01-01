import { PMTiles } from "pmtiles";
import { expect, it, vi } from "vitest";

const { addProtocol } = vi.hoisted(() => ({ addProtocol: vi.fn() }));
vi.mock("maplibre-gl", () => ({ addProtocol }));

it("registers the pmtiles protocol and passes on the archive's attribution", async () => {
    vi.spyOn(PMTiles.prototype, "getHeader").mockResolvedValue({
        tileType: 1, minZoom: 0, maxZoom: 14,
        minLon: 11, minLat: 43, maxLon: 12, maxLat: 44,
    } as Awaited<ReturnType<PMTiles["getHeader"]>>);
    vi.spyOn(PMTiles.prototype, "getMetadata").mockResolvedValue({ attribution: "© OpenStreetMap" });

    await import("./maplibre_pmtiles");

    expect(addProtocol).toHaveBeenCalledExactlyOnceWith("pmtiles", expect.any(Function));
    const load = addProtocol.mock.calls[0][1];
    const { data } = await load(
        { url: "pmtiles://https://tiles.example/map.pmtiles", type: "json" },
        new AbortController(),
    );
    expect(data).toMatchObject({ attribution: "© OpenStreetMap", maxzoom: 14 });
});
