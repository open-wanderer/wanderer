import type { RequestEvent } from "@sveltejs/kit";
import { MeilisearchApiError } from "meilisearch";
import { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

const external = vi.hoisted(() => ({
    fromFile: vi.fn(), measureGpx: vi.fn(), searchLocationReverse: vi.fn(), trails_create: vi.fn(),
}));
vi.mock("#lib/util/gpx_util.ts", () => ({ fromUpload: external.fromFile }));
vi.mock("#lib/server/gpx_measure.ts", () => ({ measureGpx: external.measureGpx }));
vi.mock("#lib/stores/search_store.ts", () => ({ searchLocationReverse: external.searchLocationReverse }));
vi.mock("#lib/stores/trail_store.ts", () => ({ trails_create: external.trails_create }));

import { PUT } from "./+server";

const preview = {
    name: "New upload", description: "", date: "2026-05-01", lat: 47, lon: 8, distance: 1000, duration: 3600,
    elevation_gain: 200, elevation_loss: 150, min_lat: 46.9, max_lat: 47.1, min_lon: 7.9, max_lon: 8.1,
    bounding_box_diagonal: 25000, point_count: 12, has_elevation: true, elevation_source: "file", waypoints: [],
};
const duplicate = { id: "existing", name: "Existing route", author_name: "another-author", domain: "remote.example" };
const corrected = { id: "corrected", name: "Corrected route", author_name: "another-author", domain: "" };
const meiliError = (code: string) => new MeilisearchApiError(
    new Response(null, { status: 400 }),
    { code, message: code, type: "invalid_request", link: "" },
);

// `hits` answers the first search (the strict query); `later` answers the following ones in order.
// Any further search finds nothing.
function request(hits: unknown[] = [], options: { force?: boolean; authenticated?: boolean; name?: string; later?: unknown[][]; file?: File; difficulty?: (string | File)[] } = {}) {
    const search = vi.fn().mockResolvedValue({ hits: [] });
    for (const answer of [hits, ...(options.later ?? [])]) search.mockResolvedValueOnce({ hits: answer });
    const index = vi.fn(() => ({ search }));
    const form = new FormData();
    form.set("file", options.file ?? new File(["<gpx/>"], "upload.gpx"));
    if (options.force) form.set("ignoreDuplicates", "true");
    if (options.name !== undefined) form.set("name", options.name);
    for (const value of options.difficulty ?? []) form.append("difficulty", value);
    const event = {
        request: new Request("http://localhost/api/v1/trail/upload", { method: "PUT", body: form }),
        locals: {
            user: options.authenticated === false ? null : { id: "uploader", actor: "own-actor" },
            settings: { privacy: { trails: "private" } },
            msUnfiltered: { index },
        },
        fetch: vi.fn(async () => Response.json({ height: [] })),
    } as unknown as RequestEvent;
    return { event, search, index };
}

const gpxFile = new Blob(["<gpx/>"]);

describe("upload of a file without positions", () => {
    it("answers 400 and creates no trail", async () => {
        vi.resetAllMocks();
        external.fromFile.mockResolvedValue({ gpxData: "<gpx/>", gpxFile });
        external.measureGpx.mockResolvedValue({ ...preview, point_count: 0 });

        const response = await PUT(request().event);

        expect(response.status).toBe(400);
        expect(await response.json()).toMatchObject({ message: "No track points" });
        expect(external.trails_create).not.toHaveBeenCalled();
    });
});

describe("upload of a file the server rejects", () => {
    it("answers 400 with the validation code and creates no trail", async () => {
        vi.resetAllMocks();
        external.fromFile.mockResolvedValue({ gpxData: "<gpx/>", gpxFile });
        // pb.send wraps the backend's answer, so the body sits under originalError.data.
        const body = { message: "Failed to measure.", data: { gpx: { code: "validation_gpx_truncated", message: "The GPX file is truncated." } } };
        external.measureGpx.mockRejectedValue(new ClientResponseError(new ClientResponseError({ status: 400, data: body })));

        const response = await PUT(request().event);

        expect(response.status).toBe(400);
        expect((await response.json()).detail.data.gpx.code).toBe("validation_gpx_truncated");
        expect(external.trails_create).not.toHaveBeenCalled();
    });
});

describe("what the upload asks the server to measure", () => {
    beforeEach(() => {
        vi.resetAllMocks();
        external.fromFile.mockResolvedValue({ gpxData: "<gpx/>", gpxFile });
        external.measureGpx.mockResolvedValue({ ...preview });
        external.searchLocationReverse.mockResolvedValue("Test location");
        external.trails_create.mockResolvedValue({ id: "created" });
    });

    it("measures the converted file once as a trail, naming it by the form's name", async () => {
        const { event } = request([], { name: "morning-run.fit" });
        await PUT(event);
        expect(external.measureGpx).toHaveBeenCalledExactlyOnceWith(event, gpxFile, { collection: "trails", filename: "morning-run.fit" });
    });

    it("sends no filename when the form has no name", async () => {
        const { event } = request();
        await PUT(event);
        expect(external.measureGpx).toHaveBeenCalledExactlyOnceWith(event, gpxFile, { collection: "trails", filename: undefined });
    });

    it("creates the trail from the preview with the same converted file", async () => {
        external.measureGpx.mockResolvedValue({
            ...preview, waypoints: [{ lat: 47.01, lon: 8.01, name: "Hut", description: "Rest", icon: "" }],
        });
        await PUT(request().event);

        expect(external.trails_create).toHaveBeenCalledOnce();
        const [created, , file] = external.trails_create.mock.calls[0];
        expect(file).toBe(gpxFile);
        expect(created).toMatchObject({
            name: "New upload", distance: 1000, elevation_gain: 200, elevation_loss: 150, duration: 3600, lat: 47, lon: 8, public: false,
        });
        expect(created.expand.waypoints_via_trail).toHaveLength(1);
        expect(created.expand.waypoints_via_trail[0]).toMatchObject({ name: "Hut", lat: 47.01, lon: 8.01 });
        expect(created.expand.waypoints_via_trail[0].id).toHaveLength(15);
    });

    it("looks up the location of the preview's start point and still creates the trail when that fails", async () => {
        const { event } = request();
        external.searchLocationReverse.mockRejectedValue(new Error("Nominatim down"));
        const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
        try {
            const response = await PUT(event);
            expect(response.status).toBe(200);
        } finally {
            warn.mockRestore();
        }
        expect(external.searchLocationReverse).toHaveBeenCalledExactlyOnceWith(47, 8, {}, event.fetch);
        expect(external.trails_create).toHaveBeenCalledOnce();
    });

    it("stores the looked-up location on the trail", async () => {
        await PUT(request().event);
        expect(external.trails_create.mock.calls[0][0].location).toBe("Test location");
    });
});

describe("targeted upload duplicate detection", () => {
    beforeEach(() => {
        vi.resetAllMocks();
        external.fromFile.mockResolvedValue({ gpxData: "<gpx/>", gpxFile });
        external.measureGpx.mockResolvedValue({ ...preview });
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

    it("compares only start point and distance for a preview without elevation", async () => {
        external.measureGpx.mockResolvedValue({
            ...preview, has_elevation: false, elevation_source: "none", elevation_gain: 0, elevation_loss: 0,
        });
        const { event, search } = request([duplicate]);
        const response = await PUT(event);

        expect(response.status).toBe(400);
        expect(await response.json()).toMatchObject({ message: "Duplicate trail", id: duplicate.id });
        expect(external.trails_create).not.toHaveBeenCalled();
        expect(search).toHaveBeenCalledExactlyOnceWith("", {
            filter: ["_geoRadius(47, 8, 100)", "distance > 950 AND distance < 1050"],
            attributesToRetrieve: ["id", "name", "author_name", "domain"],
            limit: 1,
        });
    });

    it("creates a file without elevation with the preview's 0 gain and loss and the converted file", async () => {
        external.measureGpx.mockResolvedValue({
            ...preview, has_elevation: false, elevation_source: "none", elevation_gain: 0, elevation_loss: 0,
        });
        const response = await PUT(request().event);

        expect(response.status).toBe(200);
        expect(external.trails_create).toHaveBeenCalledOnce();
        const [created, , file] = external.trails_create.mock.calls[0];
        expect(file).toBe(gpxFile);
        expect(created).toMatchObject({ elevation_gain: 0, elevation_loss: 0 });
    });

    it("creates after an empty strict and an empty candidate answer, without paging or a state lookup", async () => {
        const { event, search } = request();
        const response = await PUT(event);
        expect(response.status).toBe(200);
        expect(await response.json()).toEqual({ id: "created" });
        expect(search).toHaveBeenCalledTimes(2);
        expect(external.trails_create).toHaveBeenCalledOnce();
    });

    it.each([
        { label: "omitted", difficulty: [], expected: "" },
        { label: "empty", difficulty: [""], expected: "" },
        { label: "easy", difficulty: ["easy"], expected: "easy" },
        { label: "moderate", difficulty: ["moderate"], expected: "moderate" },
        { label: "difficult", difficulty: ["difficult"], expected: "difficult" },
    ])("persists the expected difficulty when the upload field is $label", async ({ difficulty, expected }) => {
        const { fromUpload } = await vi.importActual<typeof import("#lib/util/gpx_util.ts")>("#lib/util/gpx_util.ts");
        const { trails_create } = await vi.importActual<typeof import("#lib/stores/trail_store.ts")>("#lib/stores/trail_store.ts");
        external.fromFile.mockImplementation(fromUpload);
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

    // The server reports the file's track <type> as activity_type (db/gpx).
    async function uploadWithActivityType(activityType: string | undefined, categories: unknown[] = defaultCategories, hits: unknown[] = []) {
        external.measureGpx.mockResolvedValue({ ...preview, activity_type: activityType });
        const { event } = request(hits, { force: hits.length === 0 });
        const fetch = vi.mocked(event.fetch).mockImplementation(async (url) => {
            if (String(url).startsWith("/api/v1/category?")) return Response.json({ items: categories });
            throw new Error(`Unexpected request to ${url}`);
        });
        const categoryRequested = () => fetch.mock.calls.some(([url]) => String(url).startsWith("/api/v1/category?"));
        const response = await PUT(event);
        const created = external.trails_create.mock.calls[0]?.[0];
        return { response, categoryRequested, category: created?.category ?? "" };
    }

    it.each([
        { label: "lower case", type: "running", expected: "cat-running" },
        { label: "a different case", type: "RUNNING", expected: "cat-running" },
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
        const { response, categoryRequested, category } = await uploadWithActivityType(type);

        expect(response.status).toBe(200);
        expect(category).toBe(expected);
        expect(categoryRequested()).toBe(true);
    });

    it("prefers an instance's own category over the alias", async () => {
        const categories = [...defaultCategories, { id: "cat-cycling", name: "Cycling" }];

        const { category } = await uploadWithActivityType("cycling", categories);

        expect(category).toBe("cat-cycling");
    });

    it.each([
        { label: "has no type", type: undefined },
        { label: "has an empty type", type: "" },
    ])("does not look up categories when the GPX $label", async ({ type }) => {
        const { response, categoryRequested, category } = await uploadWithActivityType(type);

        expect(response.status).toBe(200);
        expect(categoryRequested()).toBe(false);
        expect(category).toBe("");
    });

    it("does not load categories for a rejected duplicate", async () => {
        const { response, categoryRequested } = await uploadWithActivityType("running", defaultCategories, [duplicate]);

        expect(response.status).toBe(400);
        expect(await response.json()).toMatchObject({ message: "Duplicate trail" });
        expect(categoryRequested()).toBe(false);
    });

    it("still creates the trail when the category list cannot be loaded", async () => {
        external.measureGpx.mockResolvedValue({ ...preview, activity_type: "running" });
        const { event } = request([], { force: true });
        vi.mocked(event.fetch).mockImplementation(async () => Response.json({ message: "boom" }, { status: 500 }));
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
        expect(external.fromFile).not.toHaveBeenCalled();
        expect(external.measureGpx).not.toHaveBeenCalled();
        expect(index).not.toHaveBeenCalled();
        expect(external.trails_create).not.toHaveBeenCalled();
    });

    it("does not run a candidate query or a state lookup for a preview without elevation that matched nothing", async () => {
        external.measureGpx.mockResolvedValue({
            ...preview, has_elevation: false, elevation_source: "none", elevation_gain: 0, elevation_loss: 0,
        });
        const { event, search } = request();
        expect((await PUT(event)).status).toBe(200);
        expect(search).toHaveBeenCalledOnce();
    });

    describe("a stored trail whose numbers come from terrain data", () => {
        it("is reported as the duplicate when only start point and distance match", async () => {
            const { event, search } = request([], { later: [[corrected]] });
            const response = await PUT(event);

            expect(response.status).toBe(400);
            expect(await response.json()).toMatchObject({ message: "Duplicate trail", id: "corrected", name: "Corrected route" });
            expect(external.trails_create).not.toHaveBeenCalled();
            expect(search).toHaveBeenCalledTimes(2);
            expect(search).toHaveBeenNthCalledWith(2, "", {
                filter: ["_geoRadius(47, 8, 100)", "distance > 950 AND distance < 1050", "elevation_dem = true"],
                attributesToRetrieve: ["id", "name", "author_name", "domain"],
                limit: 1,
            });
        });

        it("lets the upload through when no corrected trail matches", async () => {
            const { event, search } = request();
            const response = await PUT(event);

            expect(response.status).toBe(200);
            expect(search).toHaveBeenCalledTimes(2);
            expect(external.trails_create).toHaveBeenCalledOnce();
        });

        it("treats an index that cannot filter on elevation_dem yet as having no corrected trails", async () => {
            const { event, search } = request();
            search.mockReset();
            search.mockResolvedValueOnce({ hits: [] }).mockRejectedValueOnce(meiliError("invalid_search_filter"));
            const response = await PUT(event);

            expect(response.status).toBe(200);
            expect(external.trails_create).toHaveBeenCalledOnce();
        });

        it("answers 500 and creates nothing when the corrected search fails otherwise", async () => {
            const { event, search } = request();
            search.mockReset();
            search.mockResolvedValueOnce({ hits: [] }).mockRejectedValueOnce(meiliError("internal"));
            const response = await PUT(event);

            expect(response.status).toBe(500);
            expect(await response.json()).toMatchObject({ message: "Error checking for duplicates" });
            expect(external.trails_create).not.toHaveBeenCalled();
        });
    });

    it.each([{ lat: 0, lon: 8 }, { lat: 47, lon: 0 }])("keeps zero coordinates for %j", async (coordinates) => {
        external.measureGpx.mockResolvedValue({ ...preview, ...coordinates });
        const { event, search } = request();
        await PUT(event);
        expect(search).toHaveBeenCalledTimes(2);
        for (const [, options] of search.mock.calls) {
            expect(options.filter[0]).toBe(`_geoRadius(${coordinates.lat}, ${coordinates.lon}, 100)`);
        }
    });

    it("searches with zero measurements for a preview that measured nothing", async () => {
        external.measureGpx.mockResolvedValue({
            ...preview, lat: 0, lon: 0, distance: 0, elevation_gain: 0, elevation_loss: 0,
        });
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
        expect(external.fromFile).not.toHaveBeenCalled();
        expect(external.measureGpx).not.toHaveBeenCalled();
        expect(external.trails_create).not.toHaveBeenCalled();
    });

    it("does not create a trail if the candidate search fails", async () => {
        const { event, search } = request();
        search.mockReset();
        search.mockRejectedValue(new Error("Search unavailable"));
        const response = await PUT(event);
        expect(response.status).toBe(500);
        expect(await response.json()).toMatchObject({ message: "Error checking for duplicates" });
        expect(search).toHaveBeenCalledOnce();
        expect(external.trails_create).not.toHaveBeenCalled();
    });
});
