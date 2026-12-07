import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { POST } from "./+server";

const stateAnswer = {
  terrain_available: true,
  records: {
    abcdefghijklmno: { correctable: true, terrain: false, file_heights: true },
  },
};

function makeEvent(body: unknown, user: unknown, send = vi.fn()) {
  const fetch = vi.fn();
  const event = {
    request: new Request("http://localhost/api/v1/elevation/state", {
      method: "POST",
      body: typeof body === "string" ? body : JSON.stringify(body),
    }),
    url: new URL("http://localhost/api/v1/elevation/state"),
    fetch,
    locals: { user, pb: { send } },
  } as unknown as RequestEvent;
  return { event, send, fetch };
}

function ids(n: number): string[] {
  return Array.from({ length: n }, (_, i) => `a${String(i).padStart(14, "0")}`);
}

describe("POST /api/v1/elevation/state", () => {
  beforeEach(() => vi.clearAllMocks());

  it("answers 401 to an anonymous caller without calling the backend", async () => {
    const { event, send } = makeEvent(
      { collection: "trails", ids: ["abcdefghijklmno"] },
      null,
    );

    const res = await POST(event);

    expect(res.status).toBe(401);
    expect(send).not.toHaveBeenCalled();
    expect(event.request.bodyUsed).toBe(false);
  });

  it.each([
    ["an empty ids list", { collection: "trails", ids: [] }],
    ["101 ids", { collection: "trails", ids: ids(101) }],
    ["an id that fails the pattern", { collection: "trails", ids: ["ABCDEFGHIJKLMNO"] }],
    ["a collection other than trails and summit_logs", { collection: "lists", ids: ["abcdefghijklmno"] }],
  ])("rejects %s with 400 before calling the backend", async (_name, body) => {
    const { event, send } = makeEvent(body, { id: "u" });

    const res = await POST(event);

    expect(res.status).toBe(400);
    expect(send).not.toHaveBeenCalled();
  });

  it("forwards 100 ids once and answers the backend JSON", async () => {
    const hundred = ids(100);
    const { event, send, fetch } = makeEvent(
      { collection: "summit_logs", ids: hundred },
      { id: "u" },
      vi.fn().mockResolvedValue(stateAnswer),
    );

    const res = await POST(event);

    expect(res.status).toBe(200);
    expect(await res.json()).toEqual(stateAnswer);
    expect(send).toHaveBeenCalledTimes(1);
    const [path, options] = send.mock.calls[0];
    expect(path).toBe("/elevation/state");
    expect(options).toEqual({
      method: "POST",
      body: { collection: "summit_logs", ids: hundred },
      fetch,
    });
    expect("signal" in options).toBe(false);
  });

  it("passes a backend status and code through", async () => {
    const { event } = makeEvent(
      { collection: "trails", ids: ["abcdefghijklmno"] },
      { id: "u" },
      vi.fn().mockRejectedValue(
        new ClientResponseError({
          url: "http://db/elevation/state",
          status: 400,
          response: { message: "invalid_request" },
        }),
      ),
    );

    const res = await POST(event);

    expect(res.status).toBe(400);
    expect((await res.json()).message).toBe("invalid_request");
  });
});
