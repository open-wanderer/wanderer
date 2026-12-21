import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { POST } from "./+server";

const result = {
  id: "abcdefghijklmno",
  elevation_gain: 120,
  elevation_loss: 80,
  elevation_dem: false,
  file_has_elevation: true,
};

function makeEvent(body: unknown, user: unknown, update = vi.fn()) {
  const fetch = vi.fn();
  const collection = vi.fn(() => ({ update }));
  const event = {
    request: new Request("http://localhost/api/v1/elevation/correct", {
      method: "POST",
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
    url: new URL("http://localhost/api/v1/elevation/correct"),
    fetch,
    locals: { user, pb: { collection } },
  } as unknown as RequestEvent;
  return { event, send: update, collection, fetch };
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

  it("updates the record with only elevation_source, without any abort signal, and answers its gain, loss and elevation flags", async () => {
    const { event, send, collection, fetch } = makeEvent(
      { collection: "summit_logs", id: "abcdefghijklmno", direction: "file" },
      { id: "u" },
      vi.fn().mockResolvedValue({ ...result, collectionName: "summit_logs" }),
    );

    const res = await POST(event);

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual(result);
    expect(collection).toHaveBeenCalledWith("summit_logs");
    expect(send).toHaveBeenCalledTimes(1);
    const [id, data, options] = send.mock.calls[0];
    expect(id).toBe("abcdefghijklmno");
    expect(data).toEqual({ elevation_source: "file" });
    expect(options).toEqual({
      fields: "id,elevation_gain,elevation_loss,elevation_dem,file_has_elevation",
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
          url: "http://db/api/collections/trails/records/abcdefghijklmno",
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
