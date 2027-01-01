import { gzipSync } from "node:zlib";
import { afterEach, describe, expect, it, vi } from "vitest";
import { list, lists_show } from "./list_store";

const listId = "listabcde123456";
const withGpx = "trailwithgpx001";
const withoutGpx = "trailnogpx00001";

const track = {
    type: "FeatureCollection",
    features: [
        {
            type: "Feature",
            geometry: { type: "LineString", coordinates: [[8.1, 47.1, 512.5], [8.2, 47.2, 530]] },
            properties: { featureId: 0, segmentId: 0, coordinateProperties: { times: [null, null] }, anchors: [] },
        },
    ],
    bbox: [8.1, 47.1, 8.2, 47.2],
    wanderer: { v: 1, elevation: "file" },
};

function listResponse() {
    return Response.json({
        id: listId,
        name: "Alps",
        expand: {
            trails: [
                { id: withGpx, collectionId: "trails", gpx: "a.gpx", expand: {} },
                { id: withoutGpx, expand: {} },
            ],
        },
    });
}

function fakeFetch(trackResponse: () => Response) {
    return vi.fn(async (url: RequestInfo | URL, _config?: RequestInit) => {
        const target = String(url);
        if (target.startsWith(`/api/v1/list/${listId}`)) {
            return listResponse();
        }
        if (target === `/api/v1/trail/${withGpx}/track`) {
            return trackResponse();
        }
        if (target === `/api/v1/files/trails/${withGpx}/a.gpx`) {
            return new Response("<gpx></gpx>");
        }
        throw new Error(`unexpected request ${target}`);
    });
}

afterEach(() => vi.restoreAllMocks());

describe("lists_show track previews", () => {
    it("never publishes a cancelled list after loading a track", async () => {
        const publish = vi.spyOn(list, "set");
        const controller = new AbortController();
        const f = fakeFetch(() => {
            controller.abort();
            return new Response(gzipSync(JSON.stringify(track)));
        });
        await expect(lists_show(listId, undefined, f, controller.signal)).rejects.toMatchObject({ name: "AbortError" });
        expect(publish).not.toHaveBeenCalled();
        expect(f.mock.calls[1][1]?.signal).toBe(controller.signal);
    });

    it("requests the track of the listed trail with a gpx, sets it, and requests no file", async () => {
        const f = fakeFetch(() => new Response(gzipSync(JSON.stringify(track))));

        const result = await lists_show(listId, undefined, f);

        const urls = f.mock.calls.map((call) => String(call[0]));
        expect(urls).toContain(`/api/v1/trail/${withGpx}/track`);
        expect(urls.some((url) => url.includes(`/trail/${withoutGpx}/track`))).toBe(false);
        expect(urls.some((url) => url.startsWith("/api/v1/files/"))).toBe(false);
        expect(result.expand.trails[0].expand.track).toEqual(track);
        expect(result.expand.trails[1].expand.track).toBeUndefined();
    });

    it("falls back to the GPX text for a 404 track and requests no file for a trail without gpx", async () => {
        const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
        const f = fakeFetch(() => new Response(null, { status: 404 }));

        const result = await lists_show(listId, undefined, f);

        const urls = f.mock.calls.map((call) => String(call[0]));
        expect(urls.filter((url) => url.startsWith("/api/v1/files/"))).toEqual([`/api/v1/files/trails/${withGpx}/a.gpx`]);
        expect(result.expand.trails[0].expand.track).toBeUndefined();
        expect(result.expand.trails[0].expand.gpx_data).toBe("<gpx></gpx>");
        expect(result.expand.trails[1].expand.track).toBeUndefined();
        expect(result.expand.trails[1].expand.gpx_data).toBeUndefined();
        expect(warn).not.toHaveBeenCalled();
    });
});
