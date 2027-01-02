import { afterEach, expect, it, vi } from "vitest";
import type { Map as TrailMap } from "maplibre-gl";
import type { Trail } from "#lib/models/trail.ts";
import type { TrackCollection } from "#lib/util/track_util.ts";
import { fetchDisplayGPX, fetchTrackWithSize } from "#lib/stores/trail_store.ts";
import { detailData } from "./list_map";
import { ListTracks, prepareListRoute } from "./list_tracks";
import { candidates, refinedData, TrackRefinement, type DetailRoute } from "#lib/util/track_refinement.ts";

vi.mock("#lib/stores/trail_store.ts", () => ({
    fetchTrackWithSize: vi.fn(),
    fetchDisplayGPX: vi.fn(),
}));

const route: DetailRoute = { id: "a", gpx: "a.gpx", bounds: [-1, -1, 1, 1], diagonal: 500 };
const track = {
    type: "FeatureCollection",
    features: [0, 1].map(x => ({
        type: "Feature", geometry: { type: "LineString", coordinates: [[x, 0], [x, 1]] },
    })),
} as TrackCollection;
const entry = { track, bytes: 100 };
const load = vi.mocked(fetchTrackWithSize);
const signal = () => new AbortController().signal;
const member = (id: string) => ({ id, gpx: `${id}.gpx`, lat: 0, lon: 1 } as Trail);

afterEach(() => {
    vi.resetAllMocks();
    vi.unstubAllGlobals();
    vi.useRealTimers();
});

it("uses the backend's 5–50 metre tolerance and a strict three pixel threshold", () => {
    const routes = [500, 10000, 100000].map(diagonal => ({ ...route, diagonal }));
    expect(candidates(routes, route.bounds, 1)).toEqual([...routes].reverse());
    expect(candidates(routes, route.bounds, 5 / 3)).toEqual([routes[2], routes[1]]);
    expect(candidates(routes, route.bounds, 10)).toEqual([routes[2]]);
    expect(candidates(routes, route.bounds, 17)).toEqual([]);
    expect(candidates(routes, route.bounds, 0)).toEqual([]);
});

it("intersects bounds, supports wrapped viewports and prefers central trails on ties", () => {
    const far: DetailRoute = { ...route, id: "b", bounds: [1, 0, 2, 0] };
    expect(candidates([far, route], route.bounds, 1)).toEqual([route, far]);
    expect(candidates([far, route], [359, 0, 360, 1], 1)).toEqual([route]);
    expect(candidates([far, route], [2, 1, 3, 2], 1)).toEqual([]);
});

it("keeps feature properties and segment boundaries and never mutates the preview", () => {
    const { data } = detailData([member("a"), member("b")], 1);
    const result = refinedData(data, new Map([["a", track]]));
    expect(result.features[0].geometry).toEqual({
        type: "MultiLineString", coordinates: [[[0, 0], [0, 1]], [[1, 0], [1, 1]]],
    });
    expect(result.features[0].properties).toBe(data.features[0].properties);
    expect(result.features[1]).toBe(data.features[1]);
    expect(data.features[0].geometry.type).toBe("Point");
});

function fixture(count = 1, budget?: number) {
    vi.useFakeTimers();
    vi.stubGlobal("requestAnimationFrame", (fn: FrameRequestCallback) => setTimeout(fn, 16));
    vi.stubGlobal("cancelAnimationFrame", clearTimeout);
    const events = new Map<string, () => void>();
    let longitude = 1;
    const source = { setData: vi.fn() };
    const map = {
        getSource: () => source,
        getCanvas: () => ({ clientWidth: 800, clientHeight: 600 }),
        isMoving: () => false,
        unproject: ([x]: number[]) => ({ lng: longitude + (x - 400) / 111195, lat: 0 }),
        getBounds: () => ({
            getWest: () => longitude - 0.1, getEast: () => longitude + 0.1,
            getSouth: () => -0.1, getNorth: () => 0.1,
        }),
        on(name: string, fn: () => void) {
            events.set(name, fn);
            return { unsubscribe: () => events.delete(name) };
        },
    } as unknown as TrailMap;
    const detail = detailData(Array.from({ length: count }, (_, i) => member(String(i))), 100);
    const loader = new ListTracks(budget);
    const stop = loader.watch(map, detail);
    return { loader, map, stop, source, events, pan(lng: number) {
        events.get("movestart")!();
        longitude = lng;
        events.get("move")!();
        events.get("moveend")!();
    } };
}

it("refines only plotted search lines and reuses the same file across pans", async () => {
    const { map, stop } = fixture();
    stop();
    const loader = new TrackRefinement();
    const render = vi.fn();
    load.mockResolvedValue(entry);
    const watch = (gpx: string, visible = true) => loader.watchSearch(map, [
        { ...member("a"), gpx }, member("clustered"), member("point"), member("offscreen"), { ...member("b"), gpx: "" },
    ], {
        type: "FeatureCollection",
        features: (visible ? ["a", "point", "offscreen", "b"] : []).map(trail => ({
            type: "Feature", properties: { trail, color: "red" },
            geometry: trail === "point" ? { type: "Point", coordinates: [1, 0] } : {
                type: "LineString", coordinates: trail === "offscreen" ? [[4, 0], [5, 0]] : [[1, 0], [1, 1]],
            },
        })),
    }, render);
    const first = watch("original");
    expect(load).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(20);
    expect(render.mock.lastCall![0].features[0]).toMatchObject({
        properties: { trail: "a", color: "red" }, geometry: { type: "MultiLineString" },
    });
    first();
    watch("original", false)();
    watch("original")();
    expect(load).toHaveBeenCalledTimes(1);
    watch("replacement")();
    expect(load).toHaveBeenCalledTimes(2);
    expect(fetchDisplayGPX).not.toHaveBeenCalled();
});

it("waits for the map to settle and bounds requests at three concurrent and twenty per view", async () => {
    const { stop, events, pan } = fixture(1000);
    const pending: (() => void)[] = [];
    load.mockImplementation(() => new Promise(resolve => pending.push(() => resolve(entry))));
    await vi.advanceTimersByTimeAsync(199);
    expect(load).not.toHaveBeenCalled();
    pan(1);
    await vi.advanceTimersByTimeAsync(200);
    expect(pending).toHaveLength(3);
    while (pending.length) {
        expect(pending.length).toBeLessThanOrEqual(3);
        pending.shift()!();
        await vi.advanceTimersByTimeAsync(1);
    }
    expect(load).toHaveBeenCalledTimes(20);
    pan(1);
    await vi.advanceTimersByTimeAsync(250);
    expect(load).toHaveBeenCalledTimes(20);
    stop();
    expect(events.size).toBe(0);
});

it("shares an in-flight automatic load with a click and ignores late off-screen results", async () => {
    const { loader, source, pan, stop } = fixture(2);
    const requests: { signal: AbortSignal; finish: () => void }[] = [];
    vi.stubGlobal("fetch", (_: string, { signal }: RequestInit) =>
        new Promise(resolve => requests.push({ signal: signal!, finish: () => resolve(entry) })));
    load.mockImplementation((_record, _collection, f) => f!("test") as unknown as Promise<typeof entry>);
    await vi.advanceTimersByTimeAsync(200);
    const selected = loader.select(member("0"), signal());
    pan(20);
    expect(requests.map(r => r.signal.aborted)).toEqual([false, true]);
    await vi.advanceTimersByTimeAsync(200);
    requests.forEach(r => r.finish());
    expect(await selected).toEqual({ track });
    await vi.advanceTimersByTimeAsync(50);
    expect(source.setData).toHaveBeenCalledTimes(1);
    expect(load).toHaveBeenCalledTimes(2);
    stop();
});

it("does not cycle through evicted tracks on small moves in the same area", async () => {
    load.mockResolvedValue(entry);
    const { pan, stop, source } = fixture(10, 300);
    await vi.advanceTimersByTimeAsync(250);
    pan(1.001);
    await vi.advanceTimersByTimeAsync(250);
    expect(load).toHaveBeenCalledTimes(10);
    const drawn = source.setData.mock.lastCall![0].features;
    expect(drawn.map((f: GeoJSON.Feature) => f.geometry.type)).toEqual([
        ...Array(3).fill("MultiLineString"), ...Array(7).fill("Point"),
    ]);
    stop();
});

it("raises the ongoing decoder's cap on selection and frees cancelled candidates", async () => {
    const pending = Promise.withResolvers<typeof entry>();
    load.mockReturnValueOnce(pending.promise).mockResolvedValue(entry);
    const { loader, pan, stop, source } = fixture();
    await vi.advanceTimersByTimeAsync(200);
    const cap = load.mock.calls[0][4]!;
    expect(cap()).toBe(4 * 1024 ** 2);
    const controller = new AbortController();
    const selected = loader.select(member("0"), controller.signal);
    expect(cap()).toBe(64 * 1024 ** 2);
    controller.abort();
    pending.resolve(entry);
    await expect(selected).rejects.toMatchObject({ name: "AbortError" });
    pan(1.001);
    await vi.advanceTimersByTimeAsync(250);
    expect(load).toHaveBeenCalledTimes(2);
    expect(source.setData.mock.lastCall![0].features[0].geometry.type).toBe("MultiLineString");
    stop();
});

it("shares a failed request started after the click while metadata is delayed", async () => {
    load.mockResolvedValue(undefined);
    vi.mocked(fetchDisplayGPX).mockResolvedValue({});
    const { loader, stop } = fixture();
    const resolve = loader.selectionLoader(member("0"), signal());
    await vi.advanceTimersByTimeAsync(300);
    expect(load).toHaveBeenCalledTimes(1);
    expect(load.mock.calls[0][4]!()).toBe(64 * 1024 ** 2);
    expect(fetchDisplayGPX).not.toHaveBeenCalled();
    await resolve(member("0"));
    expect(load).toHaveBeenCalledTimes(1);
    expect(fetchDisplayGPX).toHaveBeenCalledTimes(1);
    stop();
});

it("drops the selection limit when cancelled before the automatic load starts", async () => {
    load.mockResolvedValue(entry);
    const { loader, stop } = fixture();
    const controller = new AbortController();
    loader.selectionLoader(member("0"), controller.signal);
    controller.abort();
    await vi.advanceTimersByTimeAsync(300);
    expect(load.mock.calls[0][4]!()).toBe(4 * 1024 ** 2);
    stop();
});

it("restores the background limit if metadata is cancelled after the automatic load starts", async () => {
    const pending = Promise.withResolvers<typeof entry>();
    load.mockReturnValue(pending.promise);
    const { loader, stop } = fixture();
    const controller = new AbortController();
    loader.selectionLoader(member("0"), controller.signal);
    await vi.advanceTimersByTimeAsync(200);
    const cap = load.mock.calls[0][4]!;
    expect(cap()).toBe(64 * 1024 ** 2);
    controller.abort();
    expect(cap()).toBe(4 * 1024 ** 2);
    pending.resolve(entry);
    await vi.advanceTimersByTimeAsync(50);
    expect(load).toHaveBeenCalledTimes(1);
    stop();
});

it("promotes at click time and retains an oversized result until metadata arrives", async () => {
    const pending = Promise.withResolvers<typeof entry>();
    load.mockReturnValue(pending.promise);
    const { loader, stop } = fixture(1, 50);
    await vi.advanceTimersByTimeAsync(200);
    const resolve = loader.selectionLoader(member("0"), signal());
    expect(load.mock.calls[0][4]!()).toBe(64 * 1024 ** 2);
    pending.resolve(entry);
    await vi.advanceTimersByTimeAsync(300);
    expect(await resolve(member("0"))).toEqual({ track });
    expect(load).toHaveBeenCalledTimes(1);
    stop();
});

it("rechecks the retry delay for a queued route that failed on selection", async () => {
    const pending = Promise.withResolvers<typeof entry>();
    load.mockImplementation(record => record.id === "3" ? Promise.resolve(undefined) : pending.promise);
    vi.mocked(fetchDisplayGPX).mockResolvedValue({});
    const { loader, stop } = fixture(4);
    await vi.advanceTimersByTimeAsync(200);
    await loader.select(member("3"), signal());
    pending.resolve(entry);
    await vi.advanceTimersByTimeAsync(250);
    expect(load.mock.calls.map(([r]) => r.id)).toEqual(["0", "1", "2", "3"]);
    stop();
});

it("keeps unchanged in-flight requests across editor reorder", async () => {
    const pending = Promise.withResolvers<typeof entry>();
    load.mockReturnValue(pending.promise);
    const { loader, map, stop, source } = fixture(3);
    await vi.advanceTimersByTimeAsync(200);
    stop();
    const cleanup = loader.watch(map, detailData(["2", "1", "0"].map(member), 100));
    await vi.advanceTimersByTimeAsync(250);
    pending.resolve(entry);
    await vi.advanceTimersByTimeAsync(250);
    expect(load).toHaveBeenCalledTimes(3);
    expect(source.setData.mock.lastCall![0].features.map((f: GeoJSON.Feature) => f.geometry.type))
        .toEqual(Array(3).fill("MultiLineString"));
    cleanup();
});

it("ignores single points and stationary segments without hiding markers or losing valid lines", () => {
    const { data } = detailData([member("a")], 1);
    const invalid = [[[1, 0]], [[1, 0, 3], [1, 0, 4]]].map(coordinates => ({
        ...track.features[0], geometry: { ...track.features[0].geometry, coordinates },
    }));
    const mixed = { ...track, features: invalid };
    const tracks = new Map([["a", mixed]]);
    expect(refinedData(data, tracks).features[0]).toBe(data.features[0]);
    mixed.features.push(track.features[0]);
    expect(refinedData(data, tracks).features[0].geometry).toEqual({
        type: "MultiLineString", coordinates: [[[0, 0], [0, 1]]],
    });
});

it("retains at most forty cached tracks even when they are tiny", async () => {
    const loader = new ListTracks();
    load.mockResolvedValue(entry);
    for (let i = 0; i < 41; i++) await loader.select(member(String(i)), signal());
    await loader.select(member("1"), signal());
    expect(load).toHaveBeenCalledTimes(41);
    await loader.select(member("0"), signal());
    expect(load).toHaveBeenCalledTimes(42);
});

it("stops automatic updates on navigation even when an old fetch finishes late", async () => {
    const pending = Promise.withResolvers<typeof entry>();
    load.mockReturnValue(pending.promise);
    const { stop, source } = fixture(10);
    await vi.advanceTimersByTimeAsync(200);
    stop();
    pending.resolve(entry);
    await vi.advanceTimersByTimeAsync(500);
    expect(load).toHaveBeenCalledTimes(3);
    expect(source.setData).toHaveBeenCalledTimes(1);
});

const gpxLine = (lon: number) => `<gpx><trk><trkseg><trkpt lat="47" lon="8"/>
    <trkpt lat="47" lon="${lon}"/></trkseg></trk></gpx>`;

it.each(["<gpx/>", "<html/>", gpxLine(8)])("rejects an unusable GPX before changing views: %s", gpx_data => {
    expect(() => prepareListRoute({ gpx_data })).toThrow();
});

it("keeps the preview on failure, suppresses automatic retries and allows an explicit GPX fallback", async () => {
    const { loader, source, pan, stop } = fixture();
    load.mockResolvedValue(undefined);
    vi.mocked(fetchDisplayGPX).mockResolvedValue({ gpx_data: gpxLine(8.1) });
    await vi.advanceTimersByTimeAsync(250);
    pan(1);
    await vi.advanceTimersByTimeAsync(250);
    expect(load).toHaveBeenCalledTimes(1);
    expect(source.setData).toHaveBeenCalledTimes(1);
    expect(fetchDisplayGPX).not.toHaveBeenCalled();
    const expand: Trail["expand"] = await loader.select(member("0"), signal());
    prepareListRoute(expand);
    expect(expand.gpx?.toGeoJSON().features).toHaveLength(1);
    expect(load).toHaveBeenCalledTimes(2);
    await vi.advanceTimersByTimeAsync(60_000);
    pan(1);
    await vi.advanceTimersByTimeAsync(250);
    expect(load).toHaveBeenCalledTimes(3);
    stop();
});

it("evicts least recently used routes by decoded size and invalidates changed records", async () => {
    const loader = new ListTracks(200);
    load.mockResolvedValue(entry);
    for (const id of ["a", "b", "a", "c", "a", "b"]) await loader.select(member(id), signal());
    expect(load.mock.calls.map(([r]) => r.id)).toEqual(["a", "b", "c", "b"]);
    await loader.select({ ...member("a"), updated: "new" }, signal());
    expect(load).toHaveBeenCalledTimes(5);
});
