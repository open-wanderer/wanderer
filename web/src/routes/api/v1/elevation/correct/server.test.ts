import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { POST } from "./+server";

const result = {
  id: "abcdefghijklmno",
  elevation_gain: 120,
  elevation_loss: 80,
  terrain: true,
  file_heights: true,
};

function makeEvent(body: unknown, user: unknown, send = vi.fn()) {
  const fetch = vi.fn();
  const event = {
    request: new Request("http://localhost/api/v1/elevation/correct", {
      method: "POST",
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
    url: new URL("http://localhost/api/v1/elevation/correct"),
    fetch,
    locals: { user, pb: { send } },
  } as unknown as RequestEvent;
  return { event, send, fetch };
}

describe("POST /api/v1/elevation/correct", () => {
  beforeEach(() => vi.clearAllMocks());

  it("answers 401 to an anonymous caller without calling the backend", async () => {
    const { event, send } = makeEvent(
      { collection: "trails", id: "abcdefghijklmno", direction: "dem" },
      null,
    );

    const res = await POST(event);

    expect(res.status).toBe(401);
    expect(send).not.toHaveBeenCalled();
    expect(event.request.bodyUsed).toBe(false);
  });

  it.each([
    ["a collection other than trails and summit_logs", { collection: "lists", id: "abcdefghijklmno", direction: "dem" }],
    ["an id of 14 characters", { collection: "trails", id: "abcdefghijklmn", direction: "dem" }],
    ["an unknown direction", { collection: "trails", id: "abcdefghijklmno", direction: "auto" }],
  ])("rejects %s with 400 before calling the backend", async (_name, body) => {
    const { event, send } = makeEvent(body, { id: "u" });

    const res = await POST(event);

    expect(res.status).toBe(400);
    expect(send).not.toHaveBeenCalled();
  });

  it("rejects a body that is not JSON with 400 invalid_json", async () => {
    const { event, send } = makeEvent("{not json", { id: "u" });

    const res = await POST(event);

    expect(res.status).toBe(400);
    expect((await res.json()).message).toBe("invalid_json");
    expect(send).not.toHaveBeenCalled();
  });

  it("forwards a valid body once, without any abort signal, and answers the backend JSON", async () => {
    const { event, send, fetch } = makeEvent(
      { collection: "summit_logs", id: "abcdefghijklmno", direction: "file" },
      { id: "u" },
      vi.fn().mockResolvedValue(result),
    );

    const res = await POST(event);

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual(result);
    expect(send).toHaveBeenCalledTimes(1);
    const [path, options] = send.mock.calls[0];
    expect(path).toBe("/elevation/correct");
    expect(options).toEqual({
      method: "POST",
      body: {
        collection: "summit_logs",
        id: "abcdefghijklmno",
        direction: "file",
      },
      fetch,
    });
    expect("signal" in options).toBe(false);
  });

  it("passes a backend 502 terrain_failed through with its status and code", async () => {
    const { event } = makeEvent(
      { collection: "trails", id: "abcdefghijklmno", direction: "dem" },
      { id: "u" },
      vi.fn().mockRejectedValue(
        new ClientResponseError({
          url: "http://db/elevation/correct",
          status: 502,
          response: { message: "terrain_failed" },
        }),
      ),
    );

    const res = await POST(event);

    expect(res.status).toBe(502);
    expect((await res.json()).message).toBe("terrain_failed");
  });
});
