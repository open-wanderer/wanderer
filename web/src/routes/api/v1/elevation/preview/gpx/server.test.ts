import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("$app/env/private", () => ({ BODY_SIZE_LIMIT: undefined }));
vi.mock("#lib/server/gpx_field_limit.ts", () => ({
  trackBodyLimit: vi.fn(async () => 1024 * 1024),
}));

import { POST } from "./+server";

const gpx = `<?xml version="1.0"?><gpx version="1.1" creator="t"><trk><trkseg><trkpt lat="47" lon="11"/><trkpt lat="47.001" lon="11.001"/></trkseg></trk></gpx>`;
const preview = {
  elevation_gain: 120,
  elevation_loss: 80,
  terrain: true,
  file_heights: false,
};

function makeEvent(url: string, user: unknown, send = vi.fn(), body: BodyInit = gpx) {
  const fetch = vi.fn();
  const event = {
    request: new Request(url, { method: "POST", body }),
    url: new URL(url),
    fetch,
    locals: { user, pb: { send } },
  } as unknown as RequestEvent;
  return { event, send, fetch };
}

describe("POST /api/v1/elevation/preview/gpx", () => {
  beforeEach(() => vi.clearAllMocks());

  it("answers 401 to an anonymous caller without reading the body or calling the backend", async () => {
    const { event, send } = makeEvent(
      "http://localhost/api/v1/elevation/preview/gpx",
      null,
    );

    const res = await POST(event);

    expect(res.status).toBe(401);
    expect(send).not.toHaveBeenCalled();
    expect(event.request.bodyUsed).toBe(false);
  });

  it("rejects a collection other than trails and summit_logs with 400", async () => {
    const { event, send } = makeEvent(
      "http://localhost/api/v1/elevation/preview/gpx?collection=users",
      { id: "u" },
    );

    const res = await POST(event);

    expect(res.status).toBe(400);
    expect(send).not.toHaveBeenCalled();
  });

  it("forwards the exact bytes with the GPX content type and the query, without any abort signal", async () => {
    const { event, send, fetch } = makeEvent(
      "http://localhost/api/v1/elevation/preview/gpx?collection=summit_logs",
      { id: "u" },
      vi.fn().mockResolvedValue(preview),
    );

    const res = await POST(event);

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual(preview);
    expect(send).toHaveBeenCalledTimes(1);
    const [path, options] = send.mock.calls[0];
    expect(path).toBe("/elevation/preview/gpx");
    expect(options.method).toBe("POST");
    expect(options.headers).toEqual({ "content-type": "application/gpx+xml" });
    expect(new TextDecoder().decode(options.body)).toBe(gpx);
    expect(options.query).toEqual({ collection: "summit_logs" });
    expect(options.fetch).toBe(fetch);
    expect("signal" in options).toBe(false);
  });

  it("forwards trails when the collection is omitted", async () => {
    const { event, send } = makeEvent(
      "http://localhost/api/v1/elevation/preview/gpx",
      { id: "u" },
      vi.fn().mockResolvedValue(preview),
    );

    await POST(event);

    expect(send.mock.calls[0][1].query).toEqual({ collection: "trails" });
  });

  it("refuses a body over the track limit with a 413 HttpError without calling the backend", async () => {
    const { event, send } = makeEvent(
      "http://localhost/api/v1/elevation/preview/gpx",
      { id: "u" },
      vi.fn(),
      new Uint8Array(1024 * 1024 + 1),
    );

    // handleError rethrows an HttpError, as for /api/v1/gpx/measure; SvelteKit answers it.
    await expect(POST(event)).rejects.toMatchObject({ status: 413 });
    expect(send).not.toHaveBeenCalled();
  });

  it("returns the validation code of a rejected GPX under detail.data.gpx.code", async () => {
    const body = {
      status: 400,
      message: "Failed to preview.",
      data: { gpx: { code: "validation_gpx_too_large", message: "big" } },
    };
    const { event } = makeEvent(
      "http://localhost/api/v1/elevation/preview/gpx",
      { id: "u" },
      vi.fn().mockRejectedValue(
        new ClientResponseError({ url: "http://db/elevation/preview/gpx", status: 400, data: body }),
      ),
    );

    const res = await POST(event);

    expect(res.status).toBe(400);
    expect((await res.json()).detail.data.gpx.code).toBe("validation_gpx_too_large");
  });

  it("passes a backend 503 terrain_unavailable through with its status and code", async () => {
    const { event } = makeEvent(
      "http://localhost/api/v1/elevation/preview/gpx",
      { id: "u" },
      vi.fn().mockRejectedValue(
        new ClientResponseError({
          url: "http://db/elevation/preview/gpx",
          status: 503,
          response: { message: "terrain_unavailable" },
        }),
      ),
    );

    const res = await POST(event);

    expect(res.status).toBe(503);
    expect((await res.json()).message).toBe("terrain_unavailable");
  });
});
