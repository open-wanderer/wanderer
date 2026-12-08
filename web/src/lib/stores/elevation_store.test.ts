import { APIError } from "#lib/util/api_util.ts";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type {
  ElevationBulkPlan,
} from "./elevation_store";
import {
  ELEVATION_BUSY_RETRIES,
  ELEVATION_BUSY_RETRY_DELAY_MS,
  elevation_correct,
  elevation_preview,
  elevation_preview_gpx,
  elevation_state,
  elevationAction,
  elevationErrorKey,
  planElevationBulk,
  runElevationBulk,
} from "./elevation_store";
import type {
  ElevationCorrection,
  ElevationDirection,
  ElevationRecordState,
  ElevationStateResponse,
} from "#lib/models/elevation.ts";

const correction = {
  id: "abcdefghijklmno",
  elevation_gain: 120,
  elevation_loss: 80,
};

function jsonResponse(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

describe("elevation_correct", () => {
  const fetchMock = vi.fn();

  beforeEach(() => {
    fetchMock.mockReset();
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("posts the exact JSON to the proxy and returns the parsed body", async () => {
    fetchMock.mockResolvedValue(jsonResponse(correction));

    const result = await elevation_correct("trails", "abcdefghijklmno", "dem");

    expect(result).toEqual(correction);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/api/v1/elevation/correct");
    expect(init.method).toBe("POST");
    expect(init.headers).toEqual({ "Content-Type": "application/json" });
    expect(JSON.parse(init.body)).toEqual({
      collection: "trails",
      id: "abcdefghijklmno",
      direction: "dem",
    });
    expect(init.signal).toBeUndefined();
  });

  it("rejects a 422 no_terrain_data with an APIError carrying the code", async () => {
    fetchMock.mockResolvedValue(
      jsonResponse({ message: "no_terrain_data" }, 422),
    );

    const error = await elevation_correct(
      "summit_logs",
      "abcdefghijklmno",
      "dem",
    ).catch((e) => e);

    expect(error).toBeInstanceOf(APIError);
    expect(error.status).toBe(422);
    expect(error.message).toBe("no_terrain_data");
  });
});

describe("elevation_preview", () => {
  const fetchMock = vi.fn();
  const preview = {
    elevation_gain: 120,
    elevation_loss: 80,
    terrain: true,
    file_heights: true,
  };

  beforeEach(() => {
    fetchMock.mockReset();
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("posts the exact JSON to the preview proxy and returns the parsed body", async () => {
    fetchMock.mockResolvedValue(jsonResponse(preview));

    const result = await elevation_preview("trails", "abcdefghijklmno", "dem");

    expect(result).toEqual(preview);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/api/v1/elevation/preview");
    expect(init.method).toBe("POST");
    expect(init.headers).toEqual({ "Content-Type": "application/json" });
    expect(JSON.parse(init.body)).toEqual({
      collection: "trails",
      id: "abcdefghijklmno",
      direction: "dem",
    });
    expect(init.signal).toBeUndefined();
  });

  it("rejects a 502 terrain_failed with an APIError carrying the code", async () => {
    fetchMock.mockResolvedValue(jsonResponse({ message: "terrain_failed" }, 502));

    const error = await elevation_preview(
      "summit_logs",
      "abcdefghijklmno",
      "dem",
    ).catch((e) => e);

    expect(error).toBeInstanceOf(APIError);
    expect(error.status).toBe(502);
    expect(error.message).toBe("terrain_failed");
  });
});

describe("elevation_preview_gpx", () => {
  const fetchMock = vi.fn();
  const measurement = {
    elevation_gain: 120,
    elevation_loss: 80,
    elevation_source: "dem",
    distance: 1500,
  };
  const preview = { elevation_gain: 120, elevation_loss: 80 };

  beforeEach(() => {
    fetchMock.mockReset();
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("posts the blob to the terrain measurement and returns its gain and loss", async () => {
    fetchMock.mockResolvedValue(jsonResponse(measurement));
    const blob = new Blob(["<gpx/>"], { type: "application/gpx+xml" });

    const result = await elevation_preview_gpx(blob);

    expect(result).toEqual(preview);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/api/v1/gpx/measure?collection=trails&elevation_source=dem");
    expect(init.method).toBe("POST");
    expect(init.headers).toEqual({ "content-type": "application/gpx+xml" });
    expect(init.body).toBe(blob);
    expect(init.signal).toBeUndefined();
  });

  it("sends the collection it is given", async () => {
    fetchMock.mockResolvedValue(jsonResponse(measurement));

    await elevation_preview_gpx("<gpx/>", "summit_logs");

    expect(fetchMock.mock.calls[0][0]).toBe(
      "/api/v1/gpx/measure?collection=summit_logs&elevation_source=dem",
    );
    expect(fetchMock.mock.calls[0][1].body).toBe("<gpx/>");
  });

  it("rejects a 503 terrain_unavailable with an APIError carrying the code", async () => {
    fetchMock.mockResolvedValue(
      jsonResponse({ message: "terrain_unavailable" }, 503),
    );

    const error = await elevation_preview_gpx("<gpx/>").catch((e) => e);

    expect(error).toBeInstanceOf(APIError);
    expect(error.status).toBe(503);
    expect(error.message).toBe("terrain_unavailable");
  });
});

describe("elevationErrorKey", () => {
  it("maps no_terrain_data to its own wording", () => {
    expect(elevationErrorKey(new APIError(422, "no_terrain_data"))).toBe(
      "elevation-no-terrain-data",
    );
  });

  it("maps every other failure to the general wording", () => {
    expect(elevationErrorKey(new APIError(502, "terrain_failed"))).toBe(
      "elevation-update-failed",
    );
    expect(elevationErrorKey(new TypeError("Failed to fetch"))).toBe(
      "elevation-update-failed",
    );
  });
});

function idList(n: number): string[] {
  return Array.from({ length: n }, (_, i) => `a${String(i).padStart(14, "0")}`);
}

describe("elevation_state", () => {
  const fetchMock = vi.fn();
  const empty = { terrain_available: false, records: {} };

  beforeEach(() => {
    fetchMock.mockReset();
    vi.stubGlobal("fetch", fetchMock);
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("posts collection and ids to the state proxy and returns the body", async () => {
    const answer = {
      terrain_available: true,
      records: {
        abcdefghijklmno: { correctable: true, terrain: false, file_heights: true },
      },
    };
    fetchMock.mockResolvedValue(jsonResponse(answer));

    const result = await elevation_state("trails", ["abcdefghijklmno"]);

    expect(result).toEqual(answer);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe("/api/v1/elevation/state");
    expect(init.method).toBe("POST");
    expect(JSON.parse(init.body)).toEqual({
      collection: "trails",
      ids: ["abcdefghijklmno"],
    });
  });

  it("splits 250 ids into sequential chunks of 100, 100 and 50 and merges the records", async () => {
    const all = idList(250);
    let running = 0;
    let maxRunning = 0;
    fetchMock.mockImplementation(async (_url: string, init: RequestInit) => {
      running += 1;
      maxRunning = Math.max(maxRunning, running);
      await Promise.resolve();
      running -= 1;
      const chunk: string[] = JSON.parse(init.body as string).ids;
      return jsonResponse({
        terrain_available: true,
        records: Object.fromEntries(
          chunk.map((id) => [id, { correctable: true, terrain: false, file_heights: true }]),
        ),
      });
    });

    const result = await elevation_state("trails", all);

    expect(fetchMock).toHaveBeenCalledTimes(3);
    const sizes = fetchMock.mock.calls.map(
      ([, init]) => JSON.parse(init.body).ids.length,
    );
    expect(sizes).toEqual([100, 100, 50]);
    expect(maxRunning).toBe(1);
    expect(result.terrain_available).toBe(true);
    expect(Object.keys(result.records)).toHaveLength(250);
  });

  it("reports terrain available only when every chunk said so", async () => {
    fetchMock
      .mockResolvedValueOnce(jsonResponse({ terrain_available: true, records: {} }))
      .mockResolvedValueOnce(jsonResponse({ terrain_available: false, records: {} }));

    const result = await elevation_state("trails", idList(150));

    expect(result.terrain_available).toBe(false);
  });

  it.each([
    ["a 404 answer", () => fetchMock.mockResolvedValue(jsonResponse({ message: "not found" }, 404))],
    ["a 500 answer", () => fetchMock.mockResolvedValue(jsonResponse({ message: "x" }, 500))],
    ["a rejected fetch", () => fetchMock.mockRejectedValue(new TypeError("Failed to fetch"))],
  ])("returns terrain unavailable with no records on %s", async (_name, arrange) => {
    arrange();

    expect(await elevation_state("trails", ["abcdefghijklmno"])).toEqual(empty);
  });

  it("makes no request for an empty id list", async () => {
    expect(await elevation_state("trails", [])).toEqual(empty);
    expect(fetchMock).not.toHaveBeenCalled();
  });
});

function st(terrain: boolean, fileHeights: boolean, correctable = true): ElevationRecordState {
  return { correctable, terrain, file_heights: fileHeights };
}

describe("elevationAction", () => {
  it("corrects an uncorrected correctable record with dem", () => {
    expect(elevationAction(st(false, true), true)).toBe("dem");
    expect(elevationAction(st(false, false), true)).toBe("dem");
  });

  it("restores a corrected record whose file has heights with file", () => {
    expect(elevationAction(st(true, true), true)).toBe("file");
  });

  it("offers nothing for a corrected record without file heights", () => {
    expect(elevationAction(st(true, false), true)).toBeNull();
  });

  it("offers nothing for a record that is not correctable or unknown", () => {
    expect(elevationAction(st(false, true, false), true)).toBeNull();
    expect(elevationAction(st(true, true, false), true)).toBeNull();
    expect(elevationAction(undefined, true)).toBeNull();
  });

  it("offers nothing when terrain is unavailable", () => {
    expect(elevationAction(st(false, true), false)).toBeNull();
    expect(elevationAction(st(true, true), false)).toBeNull();
  });
});

function response(
  records: Record<string, ElevationRecordState>,
  terrainAvailable = true,
): ElevationStateResponse {
  return { terrain_available: terrainAvailable, records };
}

describe("planElevationBulk", () => {
  it("corrects with dem when most correctable records are uncorrected", () => {
    const plan = planElevationBulk(
      ["a", "b", "c", "d"],
      response({ a: st(false, true), b: st(false, true), c: st(false, false), d: st(true, true) }),
    );

    expect(plan).toEqual({ direction: "dem", apply: ["a", "b", "c"], skipped: ["d"] });
  });

  it("restores with file when more than half are terrain-corrected", () => {
    const plan = planElevationBulk(
      ["a", "b", "c", "d"],
      response({ a: st(false, true), b: st(true, true), c: st(true, true), d: st(true, true) }),
    );

    expect(plan).toEqual({ direction: "file", apply: ["b", "c", "d"], skipped: ["a"] });
  });

  it("corrects on a tie", () => {
    const plan = planElevationBulk(
      ["a", "b", "c", "d"],
      response({ a: st(false, true), b: st(false, true), c: st(true, true), d: st(true, true) }),
    );

    expect(plan).toEqual({ direction: "dem", apply: ["a", "b"], skipped: ["c", "d"] });
  });

  it("skips corrected records without file heights under file", () => {
    const plan = planElevationBulk(
      ["a", "b", "c"],
      response({ a: st(true, true), b: st(true, false), c: st(true, true) }),
    );

    expect(plan).toEqual({ direction: "file", apply: ["a", "c"], skipped: ["b"] });
  });

  it("skips non-correctable and missing ids and leaves them out of the majority", () => {
    const plan = planElevationBulk(
      ["a", "b", "c", "d", "e"],
      response({
        a: st(false, true),
        b: st(true, true, false),
        c: st(true, true, false),
        d: st(true, true, false),
      }),
    );

    expect(plan).toEqual({
      direction: "dem",
      apply: ["a"],
      skipped: ["b", "c", "d", "e"],
    });
  });

  it("returns null when every record is already in the target state", () => {
    expect(
      planElevationBulk(["a", "b"], response({ a: st(true, false), b: st(true, false) })),
    ).toBeNull();
    expect(planElevationBulk(["a"], response({}))).toBeNull();
  });

  it("returns null when terrain is unavailable", () => {
    expect(
      planElevationBulk(["a"], response({ a: st(false, true) }, false)),
    ).toBeNull();
  });
});

function correctionFor(id: string): ElevationCorrection {
  return { id, elevation_gain: 1, elevation_loss: 2 };
}

function planOf(apply: string[], skipped: string[] = []): ElevationBulkPlan {
  return { direction: "dem", apply, skipped };
}

describe("runElevationBulk", () => {
  it("calls correct strictly one after the other in plan order", async () => {
    const events: string[] = [];
    const resolvers: Array<() => void> = [];
    const correct = vi.fn((id: string) => {
      events.push(`start ${id}`);
      return new Promise<ElevationCorrection>((resolve) => {
        resolvers.push(() => {
          events.push(`end ${id}`);
          resolve(correctionFor(id));
        });
      });
    });

    const run = runElevationBulk(planOf(["a", "b", "c"]), correct);
    await vi.waitFor(() => expect(resolvers).toHaveLength(1));
    expect(events).toEqual(["start a"]);
    resolvers[0]();
    await vi.waitFor(() => expect(resolvers).toHaveLength(2));
    resolvers[1]();
    await vi.waitFor(() => expect(resolvers).toHaveLength(3));
    resolvers[2]();
    await run;

    expect(events).toEqual(["start a", "end a", "start b", "end b", "start c", "end c"]);
  });

  it("continues after a failed record and reports updated, failed and skipped", async () => {
    const correct = vi.fn(async (id: string, _d: ElevationDirection) => {
      if (id === "b") throw new APIError(502, "terrain_failed");
      return correctionFor(id);
    });
    const progress: Array<[number, number]> = [];

    const result = await runElevationBulk(
      planOf(["a", "b", "c"], ["s"]),
      correct,
      (done, total) => progress.push([done, total]),
    );

    expect(correct).toHaveBeenCalledTimes(3);
    expect(correct).toHaveBeenCalledWith("a", "dem");
    expect(result.updated.map((u) => u.id)).toEqual(["a", "c"]);
    expect(result.failed).toEqual(["b"]);
    expect(result.skipped).toEqual(["s"]);
    expect(progress).toEqual([[1, 3], [2, 3], [3, 3]]);
  });

  it("retries a server_busy record after a pause and counts it updated", async () => {
    const delays: number[] = [];
    const wait = vi.fn(async (ms: number) => {
      delays.push(ms);
    });
    let calls = 0;
    const correct = vi.fn(async (id: string) => {
      calls += 1;
      if (calls <= 2) throw new APIError(503, "server_busy");
      return correctionFor(id);
    });
    const progress: Array<[number, number]> = [];

    const result = await runElevationBulk(
      planOf(["a"]),
      correct,
      (done, total) => progress.push([done, total]),
      wait,
    );

    expect(delays).toEqual([2000, 2000]);
    expect(ELEVATION_BUSY_RETRY_DELAY_MS).toBe(2000);
    expect(correct).toHaveBeenCalledTimes(3);
    expect(result.updated.map((u) => u.id)).toEqual(["a"]);
    expect(result.failed).toEqual([]);
    expect(progress).toEqual([[1, 1]]);
  });

  it("fails a record that stays busy after three retries", async () => {
    const wait = vi.fn(async () => {});
    const correct = vi.fn(async () => {
      throw new APIError(503, "server_busy");
    });

    const result = await runElevationBulk(planOf(["a"]), correct, undefined, wait);

    expect(ELEVATION_BUSY_RETRIES).toBe(3);
    expect(wait).toHaveBeenCalledTimes(3);
    expect(correct).toHaveBeenCalledTimes(4);
    expect(result.failed).toEqual(["a"]);
    expect(result.updated).toEqual([]);
  });

  it.each([
    ["a 502 terrain_failed", new APIError(502, "terrain_failed")],
    ["a TypeError", new TypeError("Failed to fetch")],
  ])("never retries %s", async (_name, error) => {
    const wait = vi.fn(async () => {});
    const correct = vi.fn(async () => {
      throw error;
    });
    const progress: Array<[number, number]> = [];

    const result = await runElevationBulk(
      planOf(["a"]),
      correct,
      (done, total) => progress.push([done, total]),
      wait,
    );

    expect(wait).not.toHaveBeenCalled();
    expect(correct).toHaveBeenCalledTimes(1);
    expect(result.failed).toEqual(["a"]);
    expect(progress).toEqual([[1, 1]]);
  });
});
