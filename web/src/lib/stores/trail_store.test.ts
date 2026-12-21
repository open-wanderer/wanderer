import type { TrailFilter } from "#lib/models/trail.ts";
import { describe, expect, it, vi } from "vitest";
import { trails_search_filter, trails_show } from "./trail_store";

async function requestedFilter(near: TrailFilter["near"]): Promise<string> {
    const filter: TrailFilter = {
        q: "",
        category: [],
        subcategory: [],
        tags: [],
        difficulty: [],
        near,
        distanceMin: 0,
        distanceMax: 100000,
        distanceLimit: 100000,
        elevationGainMin: 0,
        elevationGainMax: 10000,
        elevationGainLimit: 10000,
        elevationLossMin: 0,
        elevationLossMax: 10000,
        elevationLossLimit: 10000,
        sort: "created",
        sortOrder: "-",
    };
    const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) =>
        Response.json({ hits: [], page: 1, totalPages: 0 }),
    );

    await trails_search_filter(filter, 1, 20, request);

    expect(request).toHaveBeenCalledOnce();
    const [url, options] = request.mock.calls[0];
    expect(url).toBe("/api/v1/search/trails");
    expect(options?.method).toBe("POST");
    return JSON.parse(String(options?.body)).options.filter;
}

describe("trail search radius", () => {
    it.each([
        { lat: 47, lon: 8, radius: 2000 },
        { lat: 0, lon: 8, radius: 2000 },
        { lat: 47, lon: 0, radius: 2000 },
        { lat: 0, lon: 0, radius: 2000 },
        { lat: -47, lon: -8, radius: 5000 },
        { lat: -90, lon: -180, radius: 2000 },
        { lat: 90, lon: 180, radius: 1 },
    ])("applies exactly one radius at ($lat, $lon) with $radius metres", async (near) => {
        const filter = await requestedFilter(near);

        expect(filter.match(/_geoRadius\([^)]*\)/g)).toEqual([
            `_geoRadius(${near.lat}, ${near.lon}, ${near.radius})`,
        ]);
    });

    it.each([undefined, NaN, Infinity, -Infinity, -90.01, 90.01])(
        "omits the radius for invalid latitude %s",
        async (lat) => {
            const filter = await requestedFilter({ lat, lon: 8, radius: 2000 });

            expect(filter).not.toContain("_geoRadius");
            expect(filter).toContain("distance >= 0");
        },
    );

    it.each([undefined, NaN, Infinity, -Infinity, -180.01, 180.01])(
        "omits the radius for invalid longitude %s",
        async (lon) => {
            const filter = await requestedFilter({ lat: 47, lon, radius: 2000 });

            expect(filter).not.toContain("_geoRadius");
            expect(filter).toContain("distance >= 0");
        },
    );

    it.each([0, -1, NaN, Infinity, -Infinity])(
        "omits invalid radius %s",
        async (radius) => {
            const filter = await requestedFilter({ lat: 47, lon: 8, radius });

            expect(filter).not.toContain("_geoRadius");
            expect(filter).toContain("distance >= 0");
        },
    );
});

describe("searchResultToTrailList", () => {
    it.each([
        [{ difficulty: 0 }, "easy"],
        [{ difficulty: 1 }, "moderate"],
        [{ difficulty: 2 }, "difficult"],
        [{ difficulty: null }, undefined],
        [{ difficulty: "1" }, undefined],
        [{ difficulty: false }, undefined],
        [{ difficulty: -1 }, undefined],
    ])("decodes nullable numeric difficulty without inventing a rating: %j", async (fields, expected) => {
        const { searchResultToTrailList } = await import("./trail_store");
        const [trail] = await searchResultToTrailList([{ _geo: { lat: 47, lng: 11 }, ...fields }] as any);

        expect(trail.difficulty).toBe(expected);
    });

    it("keeps the moving time, which cards and lists prefer over the total duration", async () => {
        const { searchResultToTrailList } = await import("./trail_store");
        const { trailDisplayDuration } = await import("#lib/util/format_util.ts");
        const hit = {
            id: "trail000000001", name: "Ridge", author: "actor", author_name: "alice", author_avatar: "",
            created: 0, date: 0, public: true, completed: false, difficulty: 1, distance: 5000,
            duration: 3432, moving_duration: 1800, elevation_gain: 300, elevation_loss: 300,
            _geo: { lat: 47, lng: 11 }, tags: [],
        };

        const [trail] = await searchResultToTrailList([hit] as any);

        expect(trail.moving_duration).toBe(1800);
        expect(trailDisplayDuration(trail)).toBe(1800);
    });
});

describe("trails_show", () => {
    it.each([
        ["without the optional parameters", undefined, undefined],
        ["with a handle and a share token", "@alice@remote.example", "token"],
    ])("asks for the visible summit logs of a trail on which some are hidden, %s", async (_name, handle, share) => {
        const request = vi.fn(async (_url: RequestInfo | URL, _options?: RequestInit) =>
            Response.json({ id: "trail00000000001", expand: {} }),
        );

        await trails_show("trail00000000001", handle, share, "none", request);

        expect(request).toHaveBeenCalledOnce();
        const url = new URL(String(request.mock.calls[0][0]), "https://wanderer.test");
        expect(url.pathname).toBe("/api/v1/trail/trail00000000001");
        expect(url.searchParams.get("allow_partial")).toBe("1");
        expect(url.searchParams.get("handle")).toBe(handle ?? null);
        expect(url.searchParams.get("share")).toBe(share ?? null);
    });

    it("throws the refusal with its body so that the loaders can read the code", async () => {
        const refusal = { status: 403, message: "x", data: { content: { code: "suspended" } } };
        const request = vi.fn(async () => Response.json(refusal, { status: 403 }));

        await expect(trails_show("trail00000000001", undefined, undefined, "none", request)).rejects.toMatchObject({ status: 403, detail: refusal.data });
    });
});
