import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("$app/env/private", () => ({ BODY_SIZE_LIMIT: undefined }));
vi.mock("#lib/server/gpx_field_limit.ts", () => ({
  trackBodyLimit: vi.fn(async () => 1024 * 1024),
}));

import { POST } from "./+server";

const gpx = `<?xml version="1.0"?><gpx version="1.1" creator="t"><trk><trkseg><trkpt lat="47" lon="11"/><trkpt lat="47.001" lon="11.001"/></trkseg></trk></gpx>`;
const measurement = { name: "Walk", distance: 123, point_count: 2 };

function makeEvent(url: string, user: unknown, send = vi.fn()) {
  const fetch = vi.fn();
  const event = {
    request: new Request(url, { method: "POST", body: gpx }),
    url: new URL(url),
    fetch,
    locals: { user, pb: { send } },
  } as unknown as RequestEvent;
  return { event, send, fetch };
}

describe("POST /api/v1/gpx/measure", () => {
  beforeEach(() => vi.clearAllMocks());

  it("answers 401 to an anonymous caller without calling the backend", async () => {
    const { event, send } = makeEvent("http://localhost/api/v1/gpx/measure", null);

    const res = await POST(event);

    expect(res.status).toBe(401);
    expect(send).not.toHaveBeenCalled();
    expect(event.request.bodyUsed).toBe(false);
  });

  it("rejects a collection other than trails and summit_logs", async () => {
    const { event, send } = makeEvent(
      "http://localhost/api/v1/gpx/measure?collection=users",
      { id: "u" },
    );

    const res = await POST(event);

    expect(res.status).toBe(400);
    expect(send).not.toHaveBeenCalled();
  });

  it("forwards the exact bytes with the GPX content type and the query", async () => {
    const { event, send, fetch } = makeEvent(
      "http://localhost/api/v1/gpx/measure?collection=trails&filename=Walk.gpx",
      { id: "u" },
      vi.fn().mockResolvedValue(measurement),
    );

    const res = await POST(event);

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual(measurement);
    expect(send).toHaveBeenCalledTimes(1);
    const [path, options] = send.mock.calls[0];
    expect(path).toBe("/gpx/measure");
    expect(options.method).toBe("POST");
    expect(options.headers).toEqual({ "content-type": "application/gpx+xml" });
    expect(options.body).toBeInstanceOf(Blob);
    expect(await options.body.text()).toBe(gpx);
    expect(options.query).toEqual({ collection: "trails", filename: "Walk.gpx" });
    expect(options.fetch).toBe(fetch);
  });

  it("forwards trails when the collection is omitted", async () => {
    const { event, send } = makeEvent(
      "http://localhost/api/v1/gpx/measure",
      { id: "u" },
      vi.fn().mockResolvedValue(measurement),
    );

    await POST(event);

    expect(send.mock.calls[0][1].query).toEqual({ collection: "trails" });
  });

  it("forwards elevation_source dem and rejects any other value before calling the backend", async () => {
    const terrain = makeEvent(
      "http://localhost/api/v1/gpx/measure?elevation_source=dem",
      { id: "u" },
      vi.fn().mockResolvedValue(measurement),
    );
    await POST(terrain.event);
    expect(terrain.send.mock.calls[0][1].query).toEqual({
      collection: "trails",
      elevation_source: "dem",
    });

    const unknown = makeEvent(
      "http://localhost/api/v1/gpx/measure?elevation_source=file",
      { id: "u" },
    );
    const res = await POST(unknown.event);
    expect(res.status).toBe(400);
    expect(unknown.send).not.toHaveBeenCalled();
  });

  it("returns the validation code of a rejected GPX under detail.data.gpx.code", async () => {
    const body = {
      status: 400,
      message: "Failed to measure.",
      data: { gpx: { code: "validation_gpx_malformed", message: "bad" } },
    };
    const { event } = makeEvent(
      "http://localhost/api/v1/gpx/measure?collection=trails",
      { id: "u" },
      vi.fn().mockRejectedValue(
        new ClientResponseError({ url: "http://db/gpx/measure", status: 400, data: body }),
      ),
    );

    const res = await POST(event);

    expect(res.status).toBe(400);
    const json = await res.json();
    expect(json.detail.data.gpx.code).toBe("validation_gpx_malformed");
  });
});
