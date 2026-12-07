// Run with DUPLICATE_TEST_MEILI_URL and DUPLICATE_TEST_MEILI_KEY pointing to a test engine.
// Each run creates and removes its own index and search key.
import { randomUUID } from "node:crypto";
import type { RequestEvent } from "@sveltejs/kit";
import { Meilisearch, type SearchParams } from "meilisearch";
import { generateTenantToken } from "meilisearch/token";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const external = vi.hoisted(() => ({ measureGpx: vi.fn(), trails_create: vi.fn(), fetchElevationState: vi.fn() }));
vi.mock("#lib/util/gpx_util.ts", () => ({
    fromUpload: async () => ({ gpxData: "<gpx/>", gpxFile: new Blob(["<gpx/>"]) }),
}));
vi.mock("#lib/server/gpx_measure.ts", () => ({ measureGpx: external.measureGpx }));
vi.mock("#lib/stores/search_store.ts", () => ({ searchLocationReverse: async () => "Test location" }));
vi.mock("#lib/stores/trail_store.ts", () => ({ trails_create: external.trails_create }));
vi.mock("#lib/server/elevation.ts", () => ({ fetchElevationState: external.fetchElevationState }));
import { PUT } from "./+server";

const host = process.env.DUPLICATE_TEST_MEILI_URL;
const apiKey = process.env.DUPLICATE_TEST_MEILI_KEY;
const uid = `duplicate_regression_${randomUUID().replaceAll("-", "")}`;
const base = { distance: 1000, elevation_gain: 200, elevation_loss: 150, lat: 47, lon: 8 };
type Measurements = typeof base;

function document(id: string, measurements: Measurements = base, visible = true) {
    const { lat, lon, ...metrics } = measurements;
    return { id, ...metrics, _geo: { lat, lng: lon }, public: visible, name: "Existing route", author_name: "another-author", domain: "" };
}

describe.skipIf(!host || !apiKey)("duplicate search against Meilisearch", () => {
    let admin: Meilisearch;
    let tenantIndex: ReturnType<Meilisearch["index"]>;
    let keyUid: string | undefined;
    let created = false;
    const boundaries = (["distance", "elevation_gain", "elevation_loss"] as const).flatMap((field, i) =>
        [-50, 50].map((difference, j) => ({ field, difference, input: { ...base, distance: 20000 + 1000 * (i * 2 + j) } })),
    );

    beforeAll(async () => {
        admin = new Meilisearch({ host: host!, apiKey });
        expect((await admin.createIndex(uid, { primaryKey: "id" }).waitTask()).status).toBe("succeeded");
        created = true;
        const index = admin.index(uid);
        expect((await index.updateSettings({
            filterableAttributes: ["id", "public", "_geo", "distance", "elevation_gain", "elevation_loss"],
            pagination: { maxTotalHits: 1000 },
        }).waitTask()).status).toBe("succeeded");
        const docs = Array.from({ length: 20000 }, (_, i) => document(`unrelated-${i}`, { ...base, distance: 100000 + i }));
        docs.push(document("match"));
        docs.push(document("private", { ...base, distance: 5000 }, false));
        docs.push(document("far", { ...base, distance: 6000, lat: 47.002 }));
        docs.push(document("zero", { ...base, distance: 7000, lat: 0, lon: 0 }));
        // Stored after a terrain correction: its gain and loss are far from the file's.
        docs.push(document("terrain", { ...base, distance: 9000, elevation_gain: 900, elevation_loss: 850 }));
        // Meilisearch's radius includes its boundary, unlike the former JS < 100 comparison.
        docs.push(document("radius-boundary", { ...base, distance: 8000, lat: 47 + 100 / 6371000 * 180 / Math.PI }));
        for (const { field, difference, input } of boundaries) {
            docs.push(document(`${field}-${difference}`, { ...input, [field]: input[field] + difference }));
        }
        expect((await index.addDocuments(docs).waitTask({ timeout: 30000 })).status).toBe("succeeded");
        const key = await admin.createKey({ name: uid, actions: ["search"], indexes: [uid], expiresAt: null });
        keyUid = key.uid;
        const token = await generateTenantToken({
            apiKey: key.key, apiKeyUid: key.uid, searchRules: { [uid]: { filter: "public = true" } },
            expiresAt: new Date(Date.now() + 300000),
        });
        tenantIndex = new Meilisearch({ host: host!, apiKey: token }).index(uid);
    }, 45000);

    afterAll(async () => {
        if (created) await admin.deleteIndex(uid).waitTask();
        if (keyUid) await admin.deleteKey(keyUid);
    });

    beforeEach(() => {
        vi.resetAllMocks();
        external.trails_create.mockResolvedValue({ id: "created" });
        // No stored trail says terrain unless a test says so.
        external.fetchElevationState.mockResolvedValue({ terrain_available: true, records: {} });
    });

    const terrainState = (id: string, terrain: boolean) => ({
        terrain_available: true, records: { [id]: { correctable: false, terrain, file_heights: true } },
    });

    async function upload(measurements: Measurements & { has_elevation?: boolean }) {
        external.measureGpx.mockResolvedValue({
            name: "New upload", description: "", date: "", min_lat: 0, max_lat: 0, min_lon: 0, max_lon: 0,
            bounding_box_diagonal: 0, duration: 0, point_count: 12, has_elevation: true, elevation_source: "file", waypoints: [],
            ...measurements,
        });
        const search = vi.fn((q: string, options: SearchParams) => tenantIndex.search(q, options));
        const form = new FormData();
        form.set("file", new File(["<gpx/>"], "upload.gpx"));
        const event = {
            request: new Request("http://localhost/api/v1/trail/upload", { method: "PUT", body: form }),
            locals: { user: { id: "uploader" }, settings: { privacy: { trails: "private" } }, ms: { index: () => ({ search }) } },
            fetch: vi.fn(),
        } as unknown as RequestEvent;
        const response = await PUT(event);
        // The strict query runs first; a preview with elevation that finds nothing runs one candidate query.
        expect(search.mock.calls[0][1].limit).toBe(1);
        expect(search.mock.calls.length).toBeLessThanOrEqual(2);
        return { status: response.status, body: await response.json() };
    }

    it("finds a matching trail among 20,000 unrelated trails in one request", async () => {
        expect(await upload(base)).toMatchObject({ status: 400, body: { id: "match" } });
        expect(external.trails_create).not.toHaveBeenCalled();
    });

    it("does not expose a private duplicate through the tenant search", async () => {
        expect(await upload({ ...base, distance: 5000 })).toMatchObject({ status: 200, body: { id: "created" } });
        expect(external.trails_create).toHaveBeenCalledOnce();
    });

    it.each(boundaries)("excludes the exact $difference m boundary for $field", async ({ input }) => {
        expect((await upload(input)).status).toBe(200);
        expect(external.trails_create).toHaveBeenCalledOnce();
    });

    it("finds the stored trail for a preview without elevation, whatever gain and loss it was stored with", async () => {
        const noElevation = { ...base, elevation_gain: 0, elevation_loss: 0, has_elevation: false };
        expect(await upload(noElevation)).toMatchObject({ status: 400, body: { id: "match" } });
        expect(external.trails_create).not.toHaveBeenCalled();
    });

    it("keeps comparing gain and loss when the preview has elevation", async () => {
        const withElevation = { ...base, elevation_gain: 0, elevation_loss: 0, has_elevation: true };
        expect(await upload(withElevation)).toMatchObject({ status: 200, body: { id: "created" } });
        expect(external.trails_create).toHaveBeenCalledOnce();
    });

    it("finds a trail stored with terrain numbers when the state says terrain", async () => {
        external.fetchElevationState.mockResolvedValue(terrainState("terrain", true));
        const preview = { ...base, distance: 9000, elevation_gain: 200, elevation_loss: 150 };
        expect(await upload(preview)).toMatchObject({ status: 400, body: { id: "terrain" } });
        expect(external.fetchElevationState).toHaveBeenCalledOnce();
        expect(external.fetchElevationState.mock.calls[0].slice(1)).toEqual(["trails", ["terrain"]]);
        expect(external.trails_create).not.toHaveBeenCalled();
    });

    it("does not find that trail when the state says its numbers come from the file", async () => {
        external.fetchElevationState.mockResolvedValue(terrainState("terrain", false));
        const preview = { ...base, distance: 9000, elevation_gain: 200, elevation_loss: 150 };
        expect(await upload(preview)).toMatchObject({ status: 200, body: { id: "created" } });
        expect(external.trails_create).toHaveBeenCalledOnce();
    });

    it("excludes a distant starting point", async () => {
        expect((await upload({ ...base, distance: 6000 })).status).toBe(200);
    });

    it("searches at zero coordinates", async () => {
        expect(await upload({ ...base, distance: 7000, lat: 0, lon: 0 })).toMatchObject({ status: 400, body: { id: "zero" } });
    });

    it("uses the engine's inclusive 100 m radius", async () => {
        expect(await upload({ ...base, distance: 8000 })).toMatchObject({ status: 400, body: { id: "radius-boundary" } });
    });
});
