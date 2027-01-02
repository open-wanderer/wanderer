import type { RequestEvent } from "@sveltejs/kit";
import { expect, it, vi } from "vitest";
import { POST } from "./+server";

const config = vi.hoisted(() => ({ MAP_MAX_POLYLINES: 1 }));
vi.mock("#lib/config/map.ts", () => config);

const key = (n: number) => String(n).padStart(15, "0");
const [one, two, hidden, a, b, privateTrail] = [1, 2, 3, 4, 5, 6].map(key);

function fixture(refs = [privateTrail, a, b]) {
    const calls: string[][] = [];
    const points = [b, a].map(id => ({ id, lat: 47, lon: 8, polyline: "abcd" }));
    const pb = {
        filter: (_: string, { id }: { id: string }) => id,
        collection: (collection: string) => ({
            async getFullList({ filter, fields }: { filter: string; fields: string }) {
                const ids = filter.replace(/^\((.*)\) && polyline != ""$/, "$1").split(" || ");
                calls.push(ids);
                const rows = collection === "lists"
                    ? [{ id: two, trails: [b, a] }, { id: one, trails: refs }]
                    : points.filter(point => !filter.includes('polyline != ""') || point.polyline)
                        .map(({ id, lat, lon, polyline }) => fields === "id,polyline"
                            ? { id, polyline } : { id, lat, lon });
                return rows.filter(r => ids.includes(r.id));
            },
        }),
    };
    const post = (list_ids: unknown) => POST({
        request: new Request("http://localhost/", { method: "POST", body: JSON.stringify({ list_ids }) }),
        locals: { pb },
    } as unknown as RequestEvent);
    return { post, calls, pb, points };
}

it("keeps viewer-visible memberships in request order and fetches one shared line", async () => {
    const { post, calls } = fixture();
    const response = await post([one, hidden, two, one]);
    expect(response.headers.get("cache-control")).toContain("no-store");
    expect(await response.json()).toEqual({
        trails: [
            { id: a, listIds: [one, two], lat: 47, lon: 8, polyline: "abcd" },
            { id: b, listIds: [one, two], lat: 47, lon: 8 },
        ],
        omittedLists: false,
    });
    expect(calls).toEqual([[one, hidden, two], [privateTrail, a, b], [a, b], [a]]);
});

it("does not charge a marker against the line limit", async () => {
    const { post, points } = fixture();
    points[1].polyline = "";
    const { trails } = await (await post([one])).json();
    expect(trails[0].polyline).toBeUndefined();
    expect(trails[1].polyline).toBe("abcd");
});

it("omits a whole list with invalid coordinates even for a trail with a line", async () => {
    const { post, points } = fixture();
    points[1].lat = 123;
    expect(await (await post([one])).json()).toEqual({ trails: [], omittedLists: true });
});

it("keeps a shared trail only in complete lists", async () => {
    const missing = key(7);
    const { post, points } = fixture([a, missing]);
    points.push({ id: missing, lat: 0, lon: 0, polyline: "" });
    const result = await (await post([one, two])).json();
    expect(result.omittedLists).toBe(true);
    expect(result.trails.map((t: { listIds: string[] }) => t.listIds)).toEqual([[two], [two]]);
});

it("limits combined geometry in list order and retains the remaining markers", async ({ onTestFinished }) => {
    config.MAP_MAX_POLYLINES = 100;
    onTestFinished(() => { config.MAP_MAX_POLYLINES = 1; });
    const { post, points } = fixture();
    for (const point of points) point.polyline = "?".repeat(600_000);
    const { trails } = await (await post([one])).json();
    expect(trails[0].id).toBe(a);
    expect(trails[0].polyline.length).toBe(600_000);
    expect(trails[1]).toEqual({ id: b, lat: 47, lon: 8, listIds: [one] });
});

it("keeps a smaller line after an oversized one", async ({ onTestFinished }) => {
    config.MAP_MAX_POLYLINES = 2;
    onTestFinished(() => { config.MAP_MAX_POLYLINES = 1; });
    const { post, points } = fixture();
    points[1].polyline = "?".repeat(1024 * 1024 + 1);
    const { trails } = await (await post([one])).json();
    expect(trails.map((t: { polyline?: string }) => t.polyline)).toEqual([undefined, "abcd"]);
});

it("batches filters without cutting off a list or losing late memberships", async () => {
    const ids = Array.from({ length: 205 }, (_, i) => key(i + 10));
    const { post, calls, points } = fixture([...ids, a]);
    points.push(...ids.map(id => ({ id, lat: 47, lon: 8, polyline: "" })));
    const data = await (await post([one, two])).json();
    expect(data.omittedLists).toBe(false);
    expect(data.trails.map((t: { id: string }) => t.id)).toEqual([...ids, a, b]);
    expect(data.trails[205].listIds).toEqual([one, two]);
    expect(data.trails[205].polyline).toBe("abcd");
    expect(calls.every(group => group.length <= 100)).toBe(true);
});

it("omits lists with malformed references before building filters", async () => {
    const { post, calls } = fixture(["bad\\", a]);
    const data = await (await post([one, two])).json();
    expect(data.omittedLists).toBe(true);
    expect(data.trails[0].listIds).toEqual([two]);
    expect(calls.every(group => group.length <= 100)).toBe(true);
    expect(calls.flat()).not.toContain("bad\\");
});

it("short-circuits empty and invalid pages", async () => {
    const { post, calls } = fixture();
    expect(await (await post([])).json()).toEqual({ trails: [], omittedLists: false });
    for (const value of [null, ["bad"], Array(31).fill(one)]) expect((await post(value)).status).toBe(400);
    expect(calls).toHaveLength(0);
});

it("does not relay upstream errors", async () => {
    const { post, pb } = fixture();
    pb.collection = () => { throw Error("internal details"); };
    const response = await post([one]);
    expect(response.status).toBe(503);
    expect(await response.text()).not.toContain("internal details");
});

function overviewFixture() {
    const { pb, calls } = fixture();
    const send = vi.fn().mockResolvedValueOnce({ bounds: [7, 46, 9, 48], ids: [one, two] }).mockResolvedValue({
        lists: { [one]: [a], [two]: [b, a] },
        points: { [a]: { lat: 47, lon: 8, hasLine: true }, [b]: { lat: 46, lon: 7, hasLine: false } },
    });
    const search = vi.fn().mockResolvedValue({ hits: [{ id: two }, { id: one }] });
    const post = (viewport?: unknown, view = {}) => POST({
        request: new Request("http://localhost/", { method: "POST", body: JSON.stringify({
            q: "Alps", filter: "public = true", sort: ["name:asc"], viewport, ...view,
        }) }),
        locals: { pb: { ...pb, send }, ms: { index: () => ({ search }) } },
    } as unknown as RequestEvent);
    return { post, send, search, calls };
}

it("clusters only distinct readable markers, retaining the line and all list memberships on expansion", async () => {
    const c = key(8);
    for (const zoom of [10, 17]) {
        const { send, post } = overviewFixture();
        send.mockResolvedValue({
            lists: { [one]: [b, c, privateTrail], [two]: [a, b], [hidden]: [privateTrail] },
            points: { [a]: { lat: 47, lon: 8, hasLine: true }, [b]: { lat: 47, lon: 8 }, [c]: { lat: 47, lon: 8 } },
        });
        const data = await (await post(undefined, { zoom })).json();
        expect(data.mappedListIds).toEqual([two, one]);
        expect(data.trails[0].polyline).toBe("abcd");
        if (zoom === 10) {
            expect(data.trails).toHaveLength(1);
            expect(data.clusters).toMatchObject([{ count: 2, expansionZoom: 17 }]);
        } else {
            expect(data.clusters).toEqual([]);
            expect(data.trails.map((t: { listIds: string[] }) => t.listIds)).toEqual([[two], [two, one], [one]]);
        }
    }
});

it("estimates the initial fit without fetching geometry twice and rejects invalid views", async () => {
    const { send, post, calls } = overviewFixture();
    send.mockResolvedValue({
        lists: { [one]: [a, b] }, points: { [a]: { lat: 47, lon: 8 }, [b]: { lat: 47, lon: 8.001 } },
    });
    const data = await (await post(undefined, { fit: [900, 600] })).json();
    expect(data.clusterZoom).toBe(6);
    expect(data.clusters[0].count).toBe(2);
    expect(calls).toEqual([]);
    for (const view of [{ zoom: 31 }, { fit: [0, 100] }, { zoom: "9" }]) {
        expect((await post(undefined, view)).status).toBe(400);
    }
});

it("filters marker starts across the dateline and excludes omitted lists from counts", async () => {
    const { send, post } = overviewFixture();
    const c = key(8), d = key(9);
    send.mockResolvedValue({
        lists: { [one]: [a, b, c], [two]: [d, privateTrail] },
        points: {
            [a]: { lat: 1, lon: 179 }, [b]: { lat: 1, lon: -179 }, [c]: { lat: 1, lon: 0 },
            [d]: { lat: 1, lon: 179 }, [privateTrail]: { lat: 0, lon: 0 },
        },
    });
    const data = await (await post({ southWest: { lat: 0, lng: 170 }, northEast: { lat: 2, lng: -170 } }, { zoom: 5 })).json();
    expect(data.omittedLists).toBe(true);
    expect(data.mappedListIds).toEqual([one]);
    expect(data.clusters).toEqual([]);
    expect(data.trails.map((t: { id: string }) => t.id)).toEqual([a, b]);
});

it("groups starts without reading lines when map polylines are disabled", async ({ onTestFinished }) => {
    config.MAP_MAX_POLYLINES = 0;
    onTestFinished(() => { config.MAP_MAX_POLYLINES = 1; });
    const { send, post, calls } = overviewFixture();
    const point = { lat: 47, lon: 8, hasLine: true };
    send.mockResolvedValue({
        lists: { [one]: [a, b], [two]: [a] }, points: { [a]: point, [b]: point },
    });
    const data = await (await post(undefined, { zoom: 14 })).json();
    expect(data.trails).toEqual([]);
    expect(data.clusters).toMatchObject([{ count: 2 }]);
    expect(calls).toEqual([]);
});

it("filters authorized candidates before ranking and projects only ranked lists", async () => {
    const { post, send, search, calls } = overviewFixture();
    const data = await (await post({ southWest: { lat: -20, lng: 170 }, northEast: { lat: 20, lng: -170 } })).json();
    expect(send.mock.calls[0][1].body).toEqual({ bounds: [170, -20, -170, 20] });
    expect(send.mock.calls[1][1].body).toEqual({ ids: [two, one] });
    expect(search).toHaveBeenCalledWith("Alps", expect.objectContaining({
        filter: ["public = true", `id IN ${JSON.stringify([one, two])}`], sort: ["name:asc"], limit: 1000,
    }));
    expect(data.hits).toEqual([{ id: two }, { id: one }]);
    expect(data.trails).toEqual([
        { id: b, lat: 46, lon: 7, listIds: [two] },
        { id: a, lat: 47, lon: 8, listIds: [two, one], polyline: "abcd" },
    ]);
    expect(calls).toEqual([[a]]);
});

it("drops a list revoked between ranking and projection", async () => {
    const { send, post } = overviewFixture();
    send.mockResolvedValue({ lists: { [one]: [] }, points: {} });
    expect((await (await post()).json()).hits).toEqual([{ id: one }]);
});

it("does not fetch unranked memberships or geometry", async () => {
    const { send, search, post, calls } = overviewFixture();
    search.mockResolvedValue({ hits: [] });
    expect(await (await post()).json()).toEqual({ bounds: [7, 46, 9, 48], hits: [], trails: [], omittedLists: false });
    expect(send).toHaveBeenCalledOnce();
    expect(calls).toEqual([]);
});

it("preserves initial bounds independently of hits and never searches without candidates", async () => {
    const { send, post, search } = overviewFixture();
    send.mockReset().mockResolvedValue({ bounds: [7, 46, 9, 48], ids: [] });
    expect(await (await post()).json()).toEqual({ bounds: [7, 46, 9, 48], hits: [], trails: [], omittedLists: false });
    expect(search).not.toHaveBeenCalled();
    expect((await post({ southWest: { lat: 50, lng: 0 }, northEast: { lat: 30, lng: 1 } })).status).toBe(400);
    expect(send).toHaveBeenCalledOnce();
});
