import type { RequestEvent } from "@sveltejs/kit";
import { beforeEach, describe, expect, it, vi } from "vitest";

const external = vi.hoisted(() => ({
    fromUpload: vi.fn(), gpx2trail: vi.fn(), searchLocationReverse: vi.fn(), trails_create: vi.fn(),
}));
vi.mock("#lib/util/gpx_util.ts", () => ({ fromUpload: external.fromUpload, gpx2trail: external.gpx2trail }));
vi.mock("#lib/stores/search_store.ts", () => ({ searchLocationReverse: external.searchLocationReverse }));
vi.mock("#lib/stores/trail_store.ts", () => ({ trails_create: external.trails_create }));

import { PUT } from "./+server";

const trail = { name: "New upload", distance: 1000, elevation_gain: 200, elevation_loss: 150, lat: 47, lon: 8 };
const duplicate = { id: "existing", name: "Existing route", author_name: "another-author", domain: "remote.example" };

function request(hits: unknown[] = [], options: { force?: boolean; authenticated?: boolean; file?: File; difficulty?: (string | File)[] } = {}) {
    const search = vi.fn().mockResolvedValue({ hits });
    const index = vi.fn(() => ({ search }));
    const form = new FormData();
    form.set("file", options.file ?? new File(["<gpx/>"], "upload.gpx"));
    if (options.force) form.set("ignoreDuplicates", "true");
    for (const value of options.difficulty ?? []) form.append("difficulty", value);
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
        external.fromUpload.mockResolvedValue({ gpxData: "<gpx/>", gpxFile: new Blob(["<gpx/>"]) });
        external.gpx2trail.mockResolvedValue({ trail: { ...trail }, gpx: { hasPositions: () => false } });

        const response = await PUT(request().event);

        expect(response.status).toBe(400);
        expect(external.trails_create).not.toHaveBeenCalled();
    });
});

describe("upload of a file with positions", () => {
    beforeEach(() => {
        vi.resetAllMocks();
        external.fromUpload.mockResolvedValue({ gpxData: "<gpx/>", gpxFile: new Blob(["<gpx/>"]) });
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
        { label: "omitted", difficulty: [], expected: "" },
        { label: "empty", difficulty: [""], expected: "" },
        { label: "easy", difficulty: ["easy"], expected: "easy" },
        { label: "moderate", difficulty: ["moderate"], expected: "moderate" },
        { label: "difficult", difficulty: ["difficult"], expected: "difficult" },
    ])("persists the expected difficulty when the upload field is $label", async ({ difficulty, expected }) => {
        const { fromUpload, gpx2trail } = await vi.importActual<typeof import("#lib/util/gpx_util.ts")>("#lib/util/gpx_util.ts");
        const { trails_create } = await vi.importActual<typeof import("#lib/stores/trail_store.ts")>("#lib/stores/trail_store.ts");
        external.fromUpload.mockImplementation(fromUpload);
        external.gpx2trail.mockImplementation(gpx2trail);
        external.trails_create.mockImplementation(trails_create);

        const gpxData = `<gpx><metadata><name>New upload</name></metadata><trk><type>difficult</type><trkseg>
            <trkpt lat="0" lon="8"><ele>10</ele></trkpt><trkpt lat="0" lon="8.01"><ele>20</ele></trkpt>
        </trkseg></trk></gpx>`;
        const file = new File([gpxData], "upload.gpx", { type: "application/gpx+xml" });
        const { event, index } = request([], { file, difficulty, force: true });
        const fetch = vi.mocked(event.fetch).mockImplementation(async (url, init) => {
            if (url === "/api/v1/valhalla/height") return Response.json({ height: [] });
            if (String(url).startsWith("/api/v1/trail/form?") && init?.method === "PUT" && init.body instanceof FormData) {
                return Response.json({
                    id: "created", name: init.body.get("name"), difficulty: init.body.get("difficulty"),
                });
            }
            throw new Error(`Unexpected request to ${url}`);
        });

        const response = await PUT(event);

        expect(response.status).toBe(200);
        expect(await response.json()).toMatchObject({ id: "created", name: "New upload", difficulty: expected });
        expect(fetch).toHaveBeenCalledWith(expect.stringMatching(/^\/api\/v1\/trail\/form\?/), {
            method: "PUT", body: expect.any(FormData),
        });
        expect(index).not.toHaveBeenCalled();
    });

    // The categories a default install seeds (db/util/category_defaults.go), with a few translations.
    const defaultCategories = [
        { id: "cat-hiking", name: "Hiking", translations: { de: { name: "Wandern" }, en: { name: "Hiking" } } },
        { id: "cat-walking", name: "Walking" },
        { id: "cat-running", name: "Running" },
        { id: "cat-climbing", name: "Climbing" },
        { id: "cat-skiing", name: "Skiing" },
        { id: "cat-canoeing", name: "Canoeing" },
        { id: "cat-biking", name: "Biking", translations: { de: { name: "Radfahren" } } },
        { id: "cat-other", name: "Other" },
    ];

    async function uploadWithTrack(track: string, categories: unknown[] = defaultCategories, hits: unknown[] = []) {
        const { fromUpload, gpx2trail } = await vi.importActual<typeof import("#lib/util/gpx_util.ts")>("#lib/util/gpx_util.ts");
        const { trails_create } = await vi.importActual<typeof import("#lib/stores/trail_store.ts")>("#lib/stores/trail_store.ts");
        external.fromUpload.mockImplementation(fromUpload);
        external.gpx2trail.mockImplementation(gpx2trail);
        external.trails_create.mockImplementation(trails_create);

        const gpxData = `<gpx><trk><name>Morning run</name>${track}<trkseg>
            <trkpt lat="0" lon="8"><ele>10</ele></trkpt><trkpt lat="0" lon="8.01"><ele>20</ele></trkpt>
        </trkseg></trk></gpx>`;
        const file = new File([gpxData], "upload.gpx", { type: "application/gpx+xml" });
        const { event } = request(hits, { file, force: hits.length === 0 });
        const fetch = vi.mocked(event.fetch).mockImplementation(async (url, init) => {
            if (url === "/api/v1/valhalla/height") return Response.json({ height: [] });
            if (String(url).startsWith("/api/v1/category?")) return Response.json({ items: categories });
            if (String(url).startsWith("/api/v1/trail/form?") && init?.method === "PUT" && init.body instanceof FormData) {
                return Response.json({ id: "created", category: init.body.get("category") ?? "" });
            }
            throw new Error(`Unexpected request to ${url}`);
        });
        const categoryRequested = () => fetch.mock.calls.some(([url]) => String(url).startsWith("/api/v1/category?"));
        return { response: await PUT(event), categoryRequested };
    }

    it.each([
        { label: "lower case", type: "running", expected: "cat-running" },
        { label: "a different case", type: "RUNNING", expected: "cat-running" },
        { label: "surrounding whitespace", type: "  hiking ", expected: "cat-hiking" },
        { label: "a translated name", type: "Wandern", expected: "cat-hiking" },
        { label: "Gadgetbridge's cycling", type: "cycling", expected: "cat-biking" },
        { label: "Gadgetbridge's mountain_bike", type: "mountain_bike", expected: "cat-biking" },
        { label: "Gadgetbridge's gravel_bike", type: "gravel_bike", expected: "cat-biking" },
        { label: "road_biking", type: "road_biking", expected: "cat-biking" },
        { label: "mtb", type: "mtb", expected: "cat-biking" },
        { label: "trail_running", type: "trail_running", expected: "cat-running" },
        { label: "Strava's Run", type: "Run", expected: "cat-running" },
        { label: "Strava's Ride", type: "Ride", expected: "cat-biking" },
        { label: "Strava's Hike", type: "Hike", expected: "cat-hiking" },
        { label: "an unknown activity", type: "sailing", expected: "" },
    ])("sets the category from the GPX type when it is $label", async ({ type, expected }) => {
        const { response, categoryRequested } = await uploadWithTrack(`<type>${type}</type>`);

        expect(response.status).toBe(200);
        expect(await response.json()).toMatchObject({ id: "created", category: expected });
        expect(categoryRequested()).toBe(true);
    });

    it("prefers an instance's own category over the alias", async () => {
        const categories = [...defaultCategories, { id: "cat-cycling", name: "Cycling" }];

        const { response } = await uploadWithTrack("<type>cycling</type>", categories);

        expect(await response.json()).toMatchObject({ category: "cat-cycling" });
    });

    it.each([
        { label: "an attribute", track: `<type lang="en">running</type>` },
        { label: "two type elements", track: "<type>running</type><type>hiking</type>" },
        { label: "a nested element", track: "<type><name>running</name></type>" },
    ])("still uploads, without a category, when the type has $label", async ({ track }) => {
        const warn = vi.spyOn(console, "warn").mockImplementation(() => {});

        const { response } = await uploadWithTrack(track);

        expect(response.status).toBe(200);
        expect(await response.json()).toMatchObject({ id: "created", category: "" });
        warn.mockRestore();
    });

    it("does not load categories for a rejected duplicate", async () => {
        const { response, categoryRequested } = await uploadWithTrack("<type>running</type>", defaultCategories, [duplicate]);

        expect(response.status).toBe(400);
        expect(await response.json()).toMatchObject({ message: "Duplicate trail" });
        expect(categoryRequested()).toBe(false);
    });

    it("does not look up categories when the GPX has no type", async () => {
        const { fromUpload, gpx2trail } = await vi.importActual<typeof import("#lib/util/gpx_util.ts")>("#lib/util/gpx_util.ts");
        external.fromUpload.mockImplementation(fromUpload);
        external.gpx2trail.mockImplementation(gpx2trail);
        external.trails_create.mockResolvedValue({ id: "created" });

        const gpxData = `<gpx><trk><name>No type</name><trkseg>
            <trkpt lat="0" lon="8"><ele>10</ele></trkpt><trkpt lat="0" lon="8.01"><ele>20</ele></trkpt>
        </trkseg></trk></gpx>`;
        const { event } = request([], { file: new File([gpxData], "upload.gpx"), force: true });

        const response = await PUT(event);

        expect(response.status).toBe(200);
        expect(event.fetch).not.toHaveBeenCalledWith(expect.stringMatching(/^\/api\/v1\/category/), expect.anything());
        expect(external.trails_create.mock.calls[0][0].category ?? "").toBe("");
    });

    it("still creates the trail when the category list cannot be loaded", async () => {
        const { fromUpload, gpx2trail } = await vi.importActual<typeof import("#lib/util/gpx_util.ts")>("#lib/util/gpx_util.ts");
        external.fromUpload.mockImplementation(fromUpload);
        external.gpx2trail.mockImplementation(gpx2trail);
        external.trails_create.mockResolvedValue({ id: "created" });

        const gpxData = `<gpx><trk><name>Run</name><type>running</type><trkseg>
            <trkpt lat="0" lon="8"><ele>10</ele></trkpt><trkpt lat="0" lon="8.01"><ele>20</ele></trkpt>
        </trkseg></trk></gpx>`;
        const { event } = request([], { file: new File([gpxData], "upload.gpx"), force: true });
        vi.mocked(event.fetch).mockImplementation(async (url) => {
            if (String(url).startsWith("/api/v1/category")) return Response.json({ message: "boom" }, { status: 500 });
            return Response.json({ height: [] });
        });
        const warn = vi.spyOn(console, "warn").mockImplementation(() => {});

        const response = await PUT(event);

        expect(response.status).toBe(200);
        expect(external.trails_create).toHaveBeenCalledOnce();
        expect(external.trails_create.mock.calls[0][0].category ?? "").toBe("");
        warn.mockRestore();
    });

    it.each([
        { label: "an unknown grade", difficulty: ["extreme"] },
        { label: "a differently cased grade", difficulty: ["Moderate"] },
        { label: "whitespace", difficulty: [" "] },
        { label: "a padded grade", difficulty: [" easy "] },
        { label: "a file part even if it contains a grade", difficulty: [new File(["easy"], "grade.txt")] },
        { label: "a repeated grade", difficulty: ["easy", "easy"] },
        { label: "both a blank and a named grade", difficulty: ["", "difficult"] },
    ])("rejects $label before parsing or saving the file", async ({ difficulty }) => {
        const { event, index } = request([], { difficulty });

        const response = await PUT(event);

        expect(response.status).toBe(400);
        expect(await response.json()).toMatchObject({ message: expect.stringMatching(/^Invalid difficulty/) });
        expect(external.fromUpload).not.toHaveBeenCalled();
        expect(external.gpx2trail).not.toHaveBeenCalled();
        expect(index).not.toHaveBeenCalled();
        expect(external.trails_create).not.toHaveBeenCalled();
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
        const { event, index } = request([], { authenticated: false, force: true, difficulty: ["extreme"] });
        expect((await PUT(event)).status).toBe(401);
        expect(index).not.toHaveBeenCalled();
        expect(external.fromUpload).not.toHaveBeenCalled();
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
