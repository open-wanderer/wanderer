import type { RequestEvent } from "@sveltejs/kit";
import PocketBase from "pocketbase";
import { describe, expect, it, vi } from "vitest";
import { measureGpx } from "./gpx_measure.ts";

describe("measureGpx", () => {
  it("hands a large body to fetch without the SDK walking its bytes", async () => {
    const bytes = new Uint8Array(5 * 1024 * 1024).fill(0x20);
    const fetch = vi.fn(async () => Response.json({ point_count: 0 }));
    const event = {
      fetch,
      locals: { pb: new PocketBase("http://backend.test") },
    } as unknown as RequestEvent;

    const started = performance.now();
    await measureGpx(event, bytes, { collection: "trails" });
    const elapsed = performance.now() - started;

    expect(fetch).toHaveBeenCalledTimes(1);
    const [url, init] = fetch.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe("http://backend.test/gpx/measure?collection=trails");
    expect(init.body).toBeInstanceOf(Blob);
    expect((init.body as Blob).size).toBe(bytes.byteLength);
    expect(new Headers(init.headers).get("content-type")).toBe("application/gpx+xml");
    expect(elapsed).toBeLessThan(1500);
  });
});
