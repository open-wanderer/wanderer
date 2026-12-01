import type { RequestEvent } from "@sveltejs/kit";
import { beforeEach, describe, expect, it, vi } from "vitest";

const external = vi.hoisted(() => ({
    fromFile: vi.fn(), gpx2trail: vi.fn(), searchLocationReverse: vi.fn(), trails_create: vi.fn(),
}));
vi.mock("#lib/util/gpx_util.ts", () => ({ fromUpload: external.fromFile, gpx2trail: external.gpx2trail }));
vi.mock("#lib/stores/search_store.ts", () => ({ searchLocationReverse: external.searchLocationReverse }));
vi.mock("#lib/stores/trail_store.ts", () => ({ trails_create: external.trails_create }));

import { PUT } from "./+server";

const trail = { name: "New upload", distance: 1000, elevation_gain: 200, elevation_loss: 150, lat: 47, lon: 8 };
const duplicate = { id: "existing", name: "Existing route", author_name: "another-author", domain: "remote.example" };

function request(hits: unknown[] = [], options: { force?: boolean; authenticated?: boolean; difficulty?: string | Blob } = {}) {
    const search = vi.fn().mockResolvedValue({ hits });
    const index = vi.fn(() => ({ search }));
    const form = new FormData();
    form.set("file", new File(["<gpx/>"], "upload.gpx"));
    if (options.force) form.set("ignoreDuplicates", "true");
    if (options.difficulty !== undefined) form.set("difficulty", options.difficulty);
    const event = {
        request: new Request("http://localhost/api/v1/trail/upload", { method: "PUT", body: form }),
        locals: {
            user: options.authenticated === false ? null : { id: "uploader", actor: "own-actor" },
            settings: { privacy: { trails: "private" } },
            ms: { index },
        },
        fetch: vi.fn(async () => Response.json({ height: [] })),
    } as unknown as RequestEvent;
    return { event, search, index };
}

describe("upload of a file without positions", () => {
    it("answers 400 and creates no trail", async () => {
        vi.resetAllMocks();
        external.fromFile.mockResolvedValue({ gpxData: "<gpx/>", gpxFile: new Blob(["<gpx/>"]) });
        external.gpx2trail.mockResolvedValue({ trail: { ...trail }, gpx: { hasPositions: () => false } });

        const response = await PUT(request().event);

        expect(response.status).toBe(400);
        expect(external.trails_create).not.toHaveBeenCalled();
    });
});

describe("upload of a file with positions", () => {
    beforeEach(() => {
        vi.resetAllMocks();
        external.fromFile.mockResolvedValue({ gpxData: "<gpx/>", gpxFile: new Blob(["<gpx/>"]) });
        external.gpx2trail.mockResolvedValue({ trail: { ...trail }, gpx: { hasPositions: () => true } });
        external.searchLocationReverse.mockResolvedValue("Test location");
        external.trails_create.mockResolvedValue({ id: "created" });
    });

    it("asks the tenant search client for one matching candidate using every duplicate criterion", async () => {
        const { event, index, search } = request([duplicate]);
        const response = await PUT(event);

        expect(response.status).toBe(400);
        expect(await response.json()).toMatchObject({
            message: "Duplicate trail", id: duplicate.id, name: duplicate.name, domain: "another-author@remote.example",
        });
        expect(external.trails_create).not.toHaveBeenCalled();
        expect(index).toHaveBeenCalledWith("trails");
        expect(search).toHaveBeenCalledExactlyOnceWith("", {
            filter: [
                "_geoRadius(47, 8, 100)",
                "distance > 950 AND distance < 1050",
                "elevation_gain > 150 AND elevation_gain < 250",
                "elevation_loss > 100 AND elevation_loss < 200",
            ],
            attributesToRetrieve: ["id", "name", "author_name", "domain"],
            limit: 1,
        });
    });

    it("creates once after one empty filtered answer, without paging through other trails", async () => {
        const { event, search } = request();
        const response = await PUT(event);
        expect(response.status).toBe(200);
        expect(await response.json()).toEqual({ id: "created" });
        expect(search).toHaveBeenCalledOnce();
        expect(external.trails_create).toHaveBeenCalledOnce();
    });

    it.each([
        { label: "omitted", difficulty: undefined },
        { label: "an empty string", difficulty: "" },
        { label: "a named grade", difficulty: "difficult" },
        { label: "an arbitrary grade", difficulty: "extreme" },
        { label: "whitespace", difficulty: " " },
        { label: "an empty file part", difficulty: new Blob([]) },
    ])("does not assign a grade when the upload field is $label", async ({ difficulty }) => {
        const { gpx2trail } = await vi.importActual<typeof import("#lib/util/gpx_util.ts")>("#lib/util/gpx_util.ts");
        const gpxData = '<gpx><trk><type>difficult</type><trkseg><trkpt lat="47" lon="8"/></trkseg></trk></gpx>';
        external.fromFile.mockResolvedValue({ gpxData, gpxFile: new Blob([gpxData]) });
        external.gpx2trail.mockImplementation(gpx2trail);

        const response = await PUT(request([], { difficulty }).event);

        expect(response.status).toBe(200);
        expect(external.trails_create).toHaveBeenCalledOnce();
        expect(external.trails_create.mock.calls[0][0].difficulty).toBeUndefined();
    });

    it("writes an empty difficulty in the create form for a watcher-style upload", async () => {
        const { trails_create } = await vi.importActual<typeof import("#lib/stores/trail_store.ts")>("#lib/stores/trail_store.ts");
        external.trails_create.mockImplementation(trails_create);
        const { event, index } = request([], { force: true });
        const fetch = vi.mocked(event.fetch);
        fetch.mockResolvedValue(Response.json({ id: "created", difficulty: "" }));

        const response = await PUT(event);

        expect(response.status).toBe(200);
        expect(await response.json()).toMatchObject({ difficulty: "" });
        expect(index).not.toHaveBeenCalled();
        expect(fetch).toHaveBeenCalledExactlyOnceWith(expect.stringMatching(/^\/api\/v1\/trail\/form\?/), {
            method: "PUT", body: expect.any(FormData),
        });
        const body = fetch.mock.calls[0][1]?.body as FormData;
        expect(body.get("difficulty")).toBe("");
    });

    it.each([{ lat: 0, lon: 8 }, { lat: 47, lon: 0 }])("keeps zero coordinates for %j", async (coordinates) => {
        external.gpx2trail.mockResolvedValue({ trail: { ...trail, ...coordinates }, gpx: { hasPositions: () => true } });
        const { event, search } = request();
        await PUT(event);
        expect(search).toHaveBeenCalledOnce();
        expect(search.mock.calls[0][1].filter[0]).toBe(`_geoRadius(${coordinates.lat}, ${coordinates.lon}, 100)`);
    });

    it("retains zero defaults for absent track measurements", async () => {
        external.gpx2trail.mockResolvedValue({ trail: { name: "Missing measurements" }, gpx: { hasPositions: () => true } });
        const { event, search } = request();
        await PUT(event);
        expect(search.mock.calls[0][1].filter).toEqual([
            "_geoRadius(0, 0, 100)",
            "distance > -50 AND distance < 50",
            "elevation_gain > -50 AND elevation_gain < 50",
            "elevation_loss > -50 AND elevation_loss < 50",
        ]);
    });

    it("allows force upload without searching", async () => {
        const { event, index } = request([duplicate], { force: true });
        const response = await PUT(event);
        expect(response.status).toBe(200);
        expect(index).not.toHaveBeenCalled();
        expect(external.trails_create).toHaveBeenCalledOnce();
    });

    it("requires authentication even for force upload", async () => {
        const { event, index } = request([], { authenticated: false, force: true });
        expect((await PUT(event)).status).toBe(401);
        expect(index).not.toHaveBeenCalled();
        expect(external.fromFile).not.toHaveBeenCalled();
        expect(external.trails_create).not.toHaveBeenCalled();
    });

    it("does not create a trail if the candidate search fails", async () => {
        const { event, search } = request();
        search.mockRejectedValue(new Error("Search unavailable"));
        const response = await PUT(event);
        expect(response.status).toBe(500);
        expect(await response.json()).toMatchObject({ message: "Error checking for duplicates" });
        expect(search).toHaveBeenCalledOnce();
        expect(external.trails_create).not.toHaveBeenCalled();
    });
});
