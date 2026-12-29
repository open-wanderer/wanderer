import type { RequestEvent } from "@sveltejs/kit";
import { ClientResponseError } from "pocketbase";
import { describe, expect, it, vi } from "vitest";
import { POST } from "./+server";

function proxyRequest(body: unknown, send: ReturnType<typeof vi.fn>) {
    return {
        request: new Request("https://wanderer.test/api/v1/plugin-system/trail-send", { method: "POST", body: JSON.stringify(body) }),
        locals: { pb: { send } },
        fetch: vi.fn(),
    } as unknown as RequestEvent;
}

describe("trail send proxy", () => {
    it("preserves partial results and the v2 request without wrapping it as success", async () => {
        const body = { pluginId: "device", trailId: "trail", protocol: "v2", includeWaypoints: true, share: "shared" };
        const outcome = { ok: false, result: { status: "partial", route: { status: "transferred" }, waypointResults: [{ id: "water", status: "unknown" }], waypointCounts: { requested: 1, transferred: 0, skipped: 0, unknown: 1 }, warnings: ["provider_request_failed"] } };
        const send = vi.fn().mockResolvedValue(outcome);
        const event = proxyRequest(body, send);
        const response = await POST(event);
        expect(response.status).toBe(200);
        expect(await response.json()).toEqual(outcome);
        expect(send).toHaveBeenCalledExactlyOnceWith("/plugins/trail-send", {
            method: "POST", body, fetch: event.fetch, requestKey: null, redirect: "error",
        });
    });

    it.each([{}, { protocol: "v2", includeWaypoints: false }])("preserves the PocketBase busy discriminator (%j)", async (scope) => {
        const data = { operation: { code: "plugin_instance_busy", message: "plugin instance is busy" } };
        const send = vi.fn().mockRejectedValue(new ClientResponseError({
            status: 409, response: { status: 409, message: "plugin instance is busy", data },
        }));
        const response = await POST(proxyRequest({ pluginId: "device", trailId: "trail", ...scope }, send));
        expect(response.status).toBe(409);
        expect((await response.json()).data).toEqual(data);
        expect(send).toHaveBeenCalledTimes(1);
    });

    it("preserves a coded preflight rejection rather than wrapping it as an outcome", async () => {
        const data = { operation: { code: "send_gpx_too_large", message: "Trail GPX cannot be sent." } };
        const send = vi.fn().mockRejectedValue(new ClientResponseError({
            status: 400, response: { status: 400, message: "Trail GPX cannot be sent.", data },
        }));
        const response = await POST(proxyRequest({ pluginId: "device", trailId: "trail", protocol: "v2" }, send));
        expect(response.status).toBe(400);
        expect((await response.json()).data).toEqual(data);
        expect(send).toHaveBeenCalledTimes(1);
    });
});
