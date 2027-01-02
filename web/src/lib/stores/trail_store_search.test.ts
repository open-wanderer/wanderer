import { describe, expect, it, vi } from "vitest";
import type { TrailFilter } from "#lib/models/trail.ts";
import { sanitizeTrailFilter, selectedTrailDifficultyOptions } from "#lib/util/trail_filter_util.ts";
import { resetMapTrailCache, trails_search_bounds, trails_search_filter, trails_search_filter_pages, trails_search_map_data } from "./trail_store";
import { LngLat } from "maplibre-gl";
import { profile_trails_index } from "./profile_store";

const filter: TrailFilter = {
    q: "Bern", category: ["hiking"], subcategory: [], tags: ["alpine"], difficulty: [1],
    author: "author1", public: true, private: false, shared: false, liked: true,
    near: { lat: 46, lon: 7, radius: 25_000, name: "Fixed place" },
    distanceMin: 1_000, distanceMax: 20_000, distanceLimit: 50_000,
    elevationGainMin: 100, elevationGainMax: 1_000, elevationGainLimit: 2_000,
    elevationLossMin: 100, elevationLossMax: 1_000, elevationLossLimit: 2_000,
    sort: "distance", sortOrder: "+",
};

describe("native trail search", () => {
    function response(hits: object[] = [], page = 1, totalHits = hits.length, perPage = 48) {
        return Response.json({ hits, page, hitsPerPage: perPage, totalHits, totalPages: Math.ceil(totalHits / perPage) });
    }

    it("uses one native request and intersects text with explicit filters and the viewport", async () => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) => response([], 3, 101, 12));
        const bounds = { northEast: { lat: 49, lng: 11 }, southWest: { lat: 45, lng: 5 } };
        const result = await trails_search_filter(filter, 3, 12, request, bounds);
        expect(request).toHaveBeenCalledOnce();
        expect(request.mock.calls[0][0]).toBe("/api/v1/search/trails");
        const body = JSON.parse(String(request.mock.calls[0][1]?.body));
        expect(body.q).toBe("Bern");
        expect(body.options).toMatchObject({ page: 3, hitsPerPage: 12, sort: ["distance:asc"] });
        for (const clause of ["difficulty IN [1]", "category_id IN ['hiking']", "tags = 'alpine'", "_geoRadius(46, 7, 25000)", "max_lat >= 45 AND min_lat <= 49"]) {
            expect(body.options.filter).toContain(clause);
        }
        expect(body).not.toHaveProperty("context");
        expect(body.options).not.toHaveProperty("facets");
        expect(body.options.filter).not.toContain("id NOT IN");
        expect(result).toMatchObject({ items: [], page: 3, totalHits: 101 });
    });

    it("preserves native relevance and the engine's hit order", async () => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) => response([
            { id: "z", name: "Best match", _geo: { lat: 47, lng: 8 } },
            { id: "a", name: "Weaker match", _geo: { lat: 47, lng: 8 } },
        ]));
        const result = await trails_search_filter({ ...filter, sort: "relevance" }, 1, 48, request);
        expect(result.items.map(trail => trail.id)).toEqual(["z", "a"]);
        expect(JSON.parse(String(request.mock.calls[0][1]?.body)).options).not.toHaveProperty("sort");
    });

    it.each([
        { q: "", sortOrder: "+", expected: "created:asc" },
        { q: "", sortOrder: "-", expected: "created:desc" },
        { q: "  \t ", sortOrder: "+", expected: "created:asc" },
        { q: "  \t ", sortOrder: "-", expected: "created:desc" },
    ] as const)("sorts an empty relevance query by creation date: %j", async ({ q, sortOrder, expected }) => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) => response());
        const empty = { ...filter, q, sort: "relevance" as const, sortOrder };
        await trails_search_filter(empty, 1, 48, request);
        expect(JSON.parse(String(request.mock.calls[0][1]?.body)).options.sort).toEqual([expected]);
        expect(empty.sort).toBe("relevance");
    });

    it.each([1000, 1500, 30000])("ends pagination at the reachable 1000 hits even when Meili reports %i", async totalHits => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) => response(
            Array.from({ length: 40 }, (_, i) => ({ id: String(960 + i), name: "Trail", _geo: { lat: 47, lng: 8 } })), 21, totalHits));
        const result = await trails_search_filter(filter, 21, 48, request);
        expect(result).toMatchObject({ page: 21, totalPages: 21, totalHits });
        expect(result.items).toHaveLength(40);
        expect(request).toHaveBeenCalledOnce();
    });

    it("loads the next page directly without revalidating the entire result set", async () => {
        const request = vi.fn(async (_url: RequestInfo | URL, options?: RequestInit) => {
            const { page } = JSON.parse(String(options?.body)).options;
            return response([{ id: `page-${page}`, name: "Trail", _geo: { lat: 47, lng: 8 } }], page, 2, 1);
        });
        const first = await trails_search_filter(filter, 1, 1, request);
        const second = await trails_search_filter(filter, 2, 1, request);
        expect(first.items[0].id).toBe("page-1");
        expect(second.items[0].id).toBe("page-2");
        expect(request).toHaveBeenCalledTimes(2);
    });

    it.each([2, 30])("refreshes %i loaded pages with one bounded request and restores the page position", async pages => {
        const count = Math.min(pages * 48, 1000);
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) => response(
            Array.from({ length: count - 1 }, (_, i) => ({ id: String(i), name: "Trail", _geo: { lat: 47, lng: 8 } })), 1, 1500, count));
        const result = await trails_search_filter_pages(filter, pages, 48, request);
        expect(request).toHaveBeenCalledOnce();
        expect(JSON.parse(String(request.mock.calls[0][1]?.body)).options.hitsPerPage).toBe(count);
        expect(result).toMatchObject({ page: Math.ceil((count - 1) / 48), totalPages: 21, hitsPerPage: 48 });
    });

    it.each([
        { difficulty: [1], includeUnrated: undefined, clause: "difficulty IN [1]" },
        { difficulty: [], includeUnrated: true, clause: "difficulty IS NULL" },
        { difficulty: [1], includeUnrated: true, clause: "(difficulty IN [1] OR difficulty IS NULL)" },
    ] satisfies (Pick<TrailFilter, "difficulty" | "includeUnrated"> & { clause: string })[])("passes $clause to the map marker search", async ({ difficulty, includeUnrated, clause }) => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) => Response.json({ type: "FeatureCollection", features: [], totalHits: 7 }));
        const result = await trails_search_map_data(new LngLat(11, 49), new LngLat(5, 45), { ...filter, difficulty, includeUnrated }, 8, request);
        expect(request).toHaveBeenCalledOnce();
        expect(request.mock.calls[0][0]).toBe("/api/v1/search/trails/cluster");
        const body = JSON.parse(String(request.mock.calls[0][1]?.body));
        expect(body.q).toBe("Bern");
        expect(body.filterText).toContain("_geoRadius(46, 7, 25000)");
        expect(body.filterText).toContain(` AND ${clause} AND author = author1`);
        expect(body).not.toHaveProperty("queryContext");
        expect(result).toMatchObject({ mapTrails: [] });
        expect(result).not.toHaveProperty("trails");
    });

    it("persists explicit place labels when restoring filters", () => {
        expect(sanitizeTrailFilter(filter, filter).near.name).toBe("Fixed place");
    });
});

describe("trail difficulty search", () => {
    const defaults: TrailFilter = { ...filter, difficulty: [0, 1, 2] };

    it.each([
        { saved: undefined, expected: [0, 1, 2], clause: undefined },
        { saved: [], expected: [], clause: undefined },
        { saved: [0, 1, 2], expected: [0, 1, 2], clause: undefined },
        { saved: [2, 0, 1], expected: [2, 0, 1], clause: undefined },
        { saved: ["difficult", "easy", "moderate", "easy"], expected: [2, 0, 1], clause: undefined },
        { saved: [0], expected: [0], clause: "difficulty IN [0]" },
        { saved: [1, 2], expected: [1, 2], clause: "difficulty IN [1,2]" },
        { saved: [0, 1, 1], expected: [0, 1], clause: "difficulty IN [0,1]" },
        { saved: [1, 1, 1], expected: [1], clause: "difficulty IN [1]" },
        { saved: [], includeUnrated: true, expected: [], selected: [null], clause: "difficulty IS NULL" },
        { saved: [2, "easy", 2], includeUnrated: true, expected: [2, 0], selected: [0, 2, null], clause: "(difficulty IN [0,2] OR difficulty IS NULL)" },
        { saved: [2, 0, 1], includeUnrated: false, expected: [2, 0, 1], selected: [0, 1, 2], clause: "difficulty IN [0,1,2]" },
        { saved: [0, 1, 2], includeUnrated: true, expected: [0, 1, 2], selected: [0, 1, 2, null], clause: undefined },
        { saved: [], includeUnrated: false, expected: [], selected: [], clause: undefined },
        { saved: [], includeUnrated: "true", expected: [], selected: [], clause: undefined },
        { saved: [0, 1, 2], includeUnrated: "false", expected: [0, 1, 2], selected: [], clause: undefined },
    ])("applies the restored selection $saved (includeUnrated: $includeUnrated) only if it restricts difficulty", async ({ saved, includeUnrated, expected, selected, clause }) => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) =>
            Response.json({ hits: [], page: 1, totalHits: 0, totalPages: 0 }),
        );
        const restored = sanitizeTrailFilter(JSON.parse(JSON.stringify({ difficulty: saved, includeUnrated })), defaults);
        expect(restored.includeUnrated).toBe(typeof includeUnrated === "boolean" ? includeUnrated : undefined);
        expect(restored.difficulty).toEqual(expected);
        expect(selectedTrailDifficultyOptions(restored).map(({ value }) => value)).toEqual(selected ?? (clause ? expected : []));
        expect(sanitizeTrailFilter(JSON.parse(JSON.stringify(restored)), defaults)).toEqual(restored);
        await trails_search_filter(restored, 1, 12, request);
        const { options } = JSON.parse(String(request.mock.calls[0][1]?.body));
        if (clause) {
            expect(options.filter).toContain(` AND ${clause} AND author = author1`);
        } else {
            expect(options.filter).not.toContain("difficulty");
        }
    });

    it.each(["+", "-"] as const)("sorts by difficulty for direction %s", async (sortOrder) => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) =>
            Response.json({ hits: [], page: 1, totalPages: 0 }),
        );
        await trails_search_filter({ ...defaults, sort: "difficulty", sortOrder }, 1, 12, request);
        const { options } = JSON.parse(String(request.mock.calls[0][1]?.body));
        expect(options.sort).toEqual([`difficulty:${sortOrder === "+" ? "asc" : "desc"}`]);
        expect(options.attributesToRetrieve).toContain("difficulty");
        expect(options.attributesToRetrieve).not.toContain("difficulty_grade");
    });

    it("uses the same difficulty projection and sort for federated profiles", async () => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) =>
            Response.json({ hits: [], page: 1, totalPages: 0 }),
        );
        await profile_trails_index("@hiker@remote.example", { ...defaults, sort: "difficulty" }, 1, 12, request);
        const { options } = JSON.parse(String(request.mock.calls[0][1]?.body));
        expect(options.sort).toEqual(["difficulty:asc"]);
        expect(options.attributesToRetrieve).toContain("difficulty");
        expect(options.attributesToRetrieve).not.toContain("difficulty_grade");
        expect(options).not.toHaveProperty("filter");
    });

    it("does not let a late map detail response restore a replaced GPX file", async () => {
        const old = Promise.withResolvers<Response>();
        const started = Promise.withResolvers<void>();
        const details = (gpx: string) => Response.json({ results: [{ hits: [
            { id: "replaced", _geo: { lat: 47, lng: 8 }, gpx },
        ] }] });
        const search = (response: Promise<Response>) => trails_search_map_data(new LngLat(11, 49), new LngLat(5, 45), defaults, 15, async url => {
            if (url === "/api/v1/search/trails/cluster") return Response.json({ features: [
                { geometry: { coordinates: [8, 47] }, properties: { id: "replaced", is_large: true } },
            ] });
            started.resolve();
            return response;
        });
        const pending = search(old.promise);
        await started.promise;
        resetMapTrailCache();
        await search(Promise.resolve(details("new.gpx")));
        old.resolve(details("old.gpx"));
        await pending;
        expect((await search(Promise.resolve(details("unexpected.gpx")))).mapTrails[0].gpx).toBe("new.gpx");
    });

    it("does not invent grades for map details or markers without details", async () => {
        const request = vi.fn(async (url: RequestInfo | URL, _options?: RequestInit) =>
            url === "/api/v1/search/trails/cluster"
                ? Response.json({ features: [
                    { geometry: { coordinates: [8, 47] }, properties: { id: "unrated-detail", is_large: true } },
                    { geometry: { coordinates: [8, 48] }, properties: { id: "lightweight-marker", is_large: false } },
                ] })
                : Response.json({ results: [{ hits: [
                    { id: "unrated-detail", _geo: { lat: 47, lng: 8 }, difficulty: null },
                ] }] }),
        );
        const { mapTrails } = await trails_search_map_data(new LngLat(11, 49), new LngLat(5, 45), defaults, 8, request);
        expect(mapTrails.map(({ id, difficulty }) => [id, difficulty])).toEqual([
            ["unrated-detail", undefined],
            ["lightweight-marker", undefined],
        ]);
        const cluster = JSON.parse(String(request.mock.calls[0][1]?.body));
        expect(cluster.filterText).not.toContain("difficulty");
        const details = JSON.parse(String(request.mock.calls[1][1]?.body));
        expect(details.queries[0].attributesToRetrieve).toContain("difficulty");
        expect(details.queries[0].attributesToRetrieve).not.toContain("difficulty_grade");
    });
});

describe("filtered map extent", () => {
    it("uses the list query and filters with one zero-hit facet request and reads the returned extent", async () => {
        const requests: { q: string; options: Record<string, any> }[] = [];
        const request: typeof fetch = async (_url, options) => {
            requests.push(JSON.parse(String(options?.body)));
            return Response.json({ hits: [], totalHits: 1500, totalPages: 32, facetStats: {
                min_lat: { min: 45, max: 48 }, max_lat: { min: 46, max: 49 },
                min_lon: { min: 5, max: 9 }, max_lon: { min: 6, max: 11 },
            } });
        };
        await trails_search_filter(filter, 1, 48, request);
        const bounds = await trails_search_bounds(filter, request);
        expect(requests[1]).toEqual({ q: filter.q, options: {
            filter: expect.stringContaining(requests[0].options.filter), limit: 0,
            facets: ["min_lat", "max_lat", "min_lon", "max_lon"],
        } });
        expect(requests[1].options.filter).toContain("NOT (min_lat = 0 AND max_lat = 0 AND min_lon = 0 AND max_lon = 0)");
        expect(requests).toHaveLength(2);
        expect(bounds?.northEast.lat).toBeCloseTo(49.4);
        expect(bounds?.southWest.lat).toBeCloseTo(44.6);
        expect(bounds?.northEast.lng).toBeCloseTo(11.6);
        expect(bounds?.southWest.lng).toBeCloseTo(4.4);
    });

    it("leaves room around a point without a track", async () => {
        const request: typeof fetch = async () => Response.json({ facetStats: {
            min_lat: { min: 46 }, max_lat: { max: 46 }, min_lon: { min: 7 }, max_lon: { max: 7 },
        } });
        const bounds = await trails_search_bounds(filter, request);
        expect(bounds!.northEast.lat - bounds!.southWest.lat).toBeCloseTo(.01);
        expect(bounds!.northEast.lng - bounds!.southWest.lng).toBeCloseTo(.01);
    });

    it("returns no extent for an empty result and propagates request failures", async () => {
        expect(await trails_search_bounds(filter, async () => Response.json({ hits: [], facetStats: {} }))).toBeUndefined();
        await expect(trails_search_bounds(filter, async () => Response.json({ message: 'Unavailable' }, { status: 503 }))).rejects.toThrow('Unavailable');
    });
});
