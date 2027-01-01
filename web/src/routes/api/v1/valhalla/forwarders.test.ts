import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { POST as height } from "./height/+server";
import { POST as navigate } from "./navigate/+server";
import { POST as route } from "./route/+server";
import { POST as traceRoute } from "./trace-route/+server";

type Handler = (event: RequestEvent) => Promise<Response>;

const shapeBody = {
  costing: "bicycle",
  shape: [
    { lat: 48.1, lon: 11.5 },
    { lat: 48.2, lon: 11.6 },
  ],
};

const endpoints: Array<{
  name: string;
  handler: Handler;
  body: unknown;
  answer: unknown;
}> = [
  {
    name: "route",
    handler: route,
    body: {
      costing: "pedestrian",
      costing_options: { pedestrian: { use_hills: 0.5 } },
      directions_type: "none",
      locations: [
        { lat: 48.1, lon: 11.5 },
        { lat: 48.2, lon: 11.6 },
      ],
    },
    answer: { trip: { legs: [{ shape: "abc" }], summary: { time: 123 } } },
  },
  {
    name: "height",
    handler: height,
    body: { range: false, shape: [{ lat: 48.1, lon: 11.5 }] },
    answer: { height: [512] },
  },
  {
    name: "navigate",
    handler: navigate,
    body: { ...shapeBody, language: "xx-XX" },
    answer: {
      maneuvers: [
        { instruction: "Walk north.", length: 0.4, begin_shape_index: 0, bearing: 12 },
      ],
      shape: [
        [48.1, 11.5],
        [48.2, 11.6],
      ],
      language: "en-US",
    },
  },
  {
    name: "trace-route",
    handler: traceRoute,
    body: shapeBody,
    answer: {
      shape: [
        { lat: 48.1, lon: 11.5 },
        { lat: 48.2, lon: 11.6 },
      ],
    },
  },
];

function makeEvent(name: string, body: unknown, user: unknown, send = vi.fn()) {
  const fetch = vi.fn();
  const url = `http://localhost/api/v1/valhalla/${name}`;
  const event = {
    request: new Request(url, {
      method: "POST",
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
    url: new URL(url),
    fetch,
    locals: { user, pb: { send } },
  } as unknown as RequestEvent;
  return { event, send, fetch };
}

function backendError(
  status: number,
  message: string,
  data: Record<string, unknown> = {},
): ClientResponseError {
  return new ClientResponseError({
    status,
    response: { status, message, data },
  });
}

describe.each(endpoints)("POST /api/v1/valhalla/$name", ({ name, handler, body, answer }) => {
  beforeEach(() => vi.clearAllMocks());

  it("answers 401 to an anonymous caller without reading the body or calling the backend", async () => {
    const { event, send } = makeEvent(name, body, null);

    const res = await handler(event);

    expect(res.status).toBe(401);
    expect(send).not.toHaveBeenCalled();
    expect(event.request.bodyUsed).toBe(false);
  });

  it("forwards the body unchanged once and answers the backend JSON", async () => {
    const { event, send, fetch } = makeEvent(
      name,
      body,
      { id: "u" },
      vi.fn().mockResolvedValue(answer),
    );

    const res = await handler(event);

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual(answer);
    expect(send).toHaveBeenCalledTimes(1);
    const [path, options] = send.mock.calls[0];
    expect(path).toBe(`/valhalla/${name}`);
    expect(options).toEqual({ method: "POST", body, fetch });
    expect(options).not.toHaveProperty("signal");
  });

  it("passes a backend 400 and its message through when routing is not configured", async () => {
    const { event } = makeEvent(
      name,
      body,
      { id: "u" },
      vi.fn().mockRejectedValue(backendError(400, "VALHALLA_URL not set")),
    );

    const res = await handler(event);

    expect(res.status).toBe(400);
    expect((await res.json()).message).toBe("VALHALLA_URL not set");
  });

  it("passes a backend 502 and its message through", async () => {
    const { event } = makeEvent(
      name,
      body,
      { id: "u" },
      vi.fn().mockRejectedValue(backendError(502, "valhalla_error")),
    );

    const res = await handler(event);

    expect(res.status).toBe(502);
    expect((await res.json()).message).toBe("valhalla_error");
  });

  it("answers 400 invalid_json for a body that is not JSON without calling the backend", async () => {
    const { event, send } = makeEvent(name, "{not json", { id: "u" });

    const res = await handler(event);

    expect(res.status).toBe(400);
    expect((await res.json()).message).toBe("invalid_json");
    expect(send).not.toHaveBeenCalled();
  });
});

describe("navigate and trace-route", () => {
  beforeEach(() => vi.clearAllMocks());

  it("navigate forwards the app body without stripping or defaulting fields", async () => {
    const appBody = { shape: shapeBody.shape, extra: "kept" };
    const { event, send } = makeEvent(
      "navigate",
      appBody,
      { id: "u" },
      vi.fn().mockResolvedValue(endpoints[2].answer),
    );

    await navigate(event);

    expect(send.mock.calls[0][1].body).toEqual(appBody);
  });

  it("trace-route answers 502 valhalla_error when the backend reports a partial match", async () => {
    const { event } = makeEvent(
      "trace-route",
      shapeBody,
      { id: "u" },
      vi
        .fn()
        .mockRejectedValue(backendError(502, "valhalla_error", { detail: "partial_match" })),
    );

    const res = await traceRoute(event);

    expect(res.status).toBe(502);
    expect((await res.json()).message).toBe("valhalla_error");
  });
});
