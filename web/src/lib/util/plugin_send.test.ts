import type { TrailSendResult } from "#lib/models/plugin_send.ts";
import { describe, expect, it, vi } from "vitest";
import { parseTrailSendResult, sendTrailToPlugin, trailSendRequest } from "./plugin_send";

const plugin = { id: "device", send: { protocol: "v2", waypoints: true } } as const;
const request = trailSendRequest(plugin, "trail", "shared", true);
const legacyRequest = trailSendRequest({ id: "legacy", send: { protocol: "v1", waypoints: false } }, "trail");
const result: TrailSendResult = {
    status: "partial",
    route: { status: "transferred" },
    remoteResource: { id: "remote", url: "https://example.com/route/remote" },
    waypointResults: [
        { id: "water", status: "transferred" },
        { id: "cafe", status: "not_transferred", reason: "provider_request_rejected" },
    ],
    waypointCounts: { requested: 2, transferred: 1, skipped: 1, unknown: 0 },
    warnings: [],
};

describe("trail send protocol", () => {
    it("uses v2 for either scope and preserves the exact legacy request shape", () => {
        expect(request).toEqual({ pluginId: "device", trailId: "trail", share: "shared", protocol: "v2", includeWaypoints: true });
        expect(trailSendRequest(plugin, "trail")).toEqual({ pluginId: "device", trailId: "trail", protocol: "v2", includeWaypoints: false });
        expect(trailSendRequest({ ...plugin, send: { protocol: "v2", waypoints: false } }, "trail", undefined, true).includeWaypoints).toBe(false);
        expect(legacyRequest).toEqual({ pluginId: "legacy", trailId: "trail" });
    });

    it("preserves partial acknowledgements and safe target links", async () => {
        const f = vi.fn().mockResolvedValue(Response.json({ ok: false, result }));
        expect(await sendTrailToPlugin(request, f)).toEqual(result);
        expect(f).toHaveBeenCalledTimes(1);
        expect(f).toHaveBeenCalledWith("/api/v1/plugin-system/trail-send", expect.objectContaining({
            method: "POST", body: JSON.stringify(request), redirect: "error",
        }));
        expect(parseTrailSendResult({ ...result, remoteResource: { id: "remote", url: "javascript:alert(1)" } })?.remoteResource?.url).toBeUndefined();
    });

    it.each([
        ["connection lost", () => Promise.reject(new TypeError("network failure"))],
        ["invalid JSON", () => Promise.resolve(new Response("invalid"))],
        ["missing result", () => Promise.resolve(Response.json({ ok: true }))],
        ["conflicting acknowledgement", () => Promise.resolve(Response.json({ ok: true, result }))],
        ["proxy timeout", () => Promise.resolve(new Response("timeout", { status: 408 }))],
        ["proxy failure", () => Promise.resolve(new Response("upstream lost", { status: 502 }))],
    ])("reports %s as unknown without repeating the transfer", async (_name, response) => {
        const f = vi.fn(response);
        const outcome = await sendTrailToPlugin(request, f);
        expect(outcome.status).toBe("unknown");
        expect(outcome.route.status).toBe("unknown");
        expect(f).toHaveBeenCalledTimes(1);
    });

    it("treats a v2 bad request as preflight but a v1 bad request as uncertain", async () => {
        const f = () => Promise.resolve(new Response("unsupported", { status: 400 }));
        expect((await sendTrailToPlugin(request, f)).status).toBe("failed");
        expect((await sendTrailToPlugin(legacyRequest, f)).status).toBe("unknown");
    });

    it.each([
        "send_gpx_unusable", "send_gpx_missing", "send_gpx_invalid", "send_gpx_too_large",
        "send_input_changed", "send_input_too_large", "send_auth_unavailable",
        "send_runtime_unavailable", "plugin_instance_unavailable",
    ])("recognizes a coded preflight error (%s) without passing provider text through", async (code) => {
        const response = () => Promise.resolve(Response.json({
            message: "untrusted error text", data: { operation: { code, message: "untrusted error text" } },
        }, { status: 400 }));
        const outcome = await sendTrailToPlugin(request, response);
        expect(outcome.status).toBe("failed");
        expect(outcome.route).toEqual({ status: "not_transferred", reason: code });
        expect(JSON.stringify(outcome)).not.toContain("untrusted error text");
    });

    it("does not mistake a late or uncoded legacy error for a preflight failure", async () => {
        for (const [status, code, want] of [
            [400, "plugin_instance_unavailable", "failed"],
            [400, "plugin_instance_busy", "unknown"],
            [400, "provider_request_rejected", "unknown"],
            [400, "constructor", "unknown"],
            [400, "__proto__", "unknown"],
            [409, "plugin_instance_unavailable", "unknown"],
            [502, "plugin_instance_unavailable", "unknown"],
        ] as const) {
            const outcome = await sendTrailToPlugin(legacyRequest, async () => Response.json({
                data: { operation: { code } },
            }, { status }));
            expect(outcome.status).toBe(want);
            expect(outcome.route.reason).toBe(want === "failed" ? code : undefined);
        }
    });

    it.each([request, legacyRequest])("maps the exact PocketBase busy code for $pluginId and does not retry", async (input) => {
        const f = vi.fn().mockResolvedValue(Response.json({
            status: 409, message: "plugin instance is busy",
            data: { operation: { code: "plugin_instance_busy", message: "plugin instance is busy" } },
        }, { status: 409 }));
        const outcome = await sendTrailToPlugin(input, f);
        expect(outcome.status).toBe("failed");
        expect(outcome.route).toEqual({ status: "not_transferred", reason: "plugin_instance_busy" });
        expect(f).toHaveBeenCalledTimes(1);
    });

    it("does not call other 409s busy", async () => {
        const outcome = await sendTrailToPlugin(request, async () => Response.json({
            data: { operation: { code: "other_conflict" } },
        }, { status: 409 }));
        expect(outcome.status).toBe("unknown");
        expect(outcome.route.reason).toBeUndefined();
    });

    it("accepts the legacy acknowledgement only with an explicit ok", async () => {
        expect((await sendTrailToPlugin(legacyRequest, async () => Response.json({ ok: true }))).status).toBe("complete");
        expect((await sendTrailToPlugin(legacyRequest, async () => Response.json({ ok: false }))).status).toBe("unknown");
    });

    it("rejects duplicate ids, inconsistent counts or a result with a contradictory route status", () => {
        expect(parseTrailSendResult({ ...result, status: "complete" })).toBeUndefined();
        expect(parseTrailSendResult({ ...result, status: "failed" })).toBeUndefined();
        expect(parseTrailSendResult({ ...result, route: { status: "unknown" } })).toBeUndefined();
        expect(parseTrailSendResult({ ...result, waypointResults: [result.waypointResults[0], result.waypointResults[0]] })).toBeUndefined();
        expect(parseTrailSendResult({ ...result, waypointCounts: { ...result.waypointCounts, transferred: 2 } })).toBeUndefined();
    });

    it("keeps a failed send with a known destination, without accepting contradictory transfers", async () => {
        const failed: TrailSendResult = {
            ...result,
            status: "failed",
            route: { status: "not_transferred", reason: "provider_request_rejected" },
            waypointResults: [result.waypointResults[1]],
            waypointCounts: { requested: 1, transferred: 0, skipped: 1, unknown: 0 },
        };
        expect(await sendTrailToPlugin(request, async () => Response.json({ ok: false, result: failed }))).toEqual(failed);
        for (const url of ["javascript:alert(1)", "/local", "https://["]) {
            const receipt = parseTrailSendResult({ ...failed, remoteResource: { id: "remote", url } });
            expect(receipt).toEqual({ ...failed, remoteResource: { id: "remote", url: undefined } });
        }
        expect(parseTrailSendResult({ ...failed, route: { status: "unknown" } })).toBeUndefined();
        expect(parseTrailSendResult({ ...failed, route: { status: "transferred" } })).toBeUndefined();
        expect(parseTrailSendResult({
            ...failed, waypointResults: [{ id: "cafe", status: "unknown" }],
            waypointCounts: { requested: 1, transferred: 0, skipped: 0, unknown: 1 },
        })).toBeUndefined();
        expect(parseTrailSendResult({
            ...failed, waypointResults: [{ id: "cafe", status: "transferred" }],
            waypointCounts: { requested: 1, transferred: 1, skipped: 0, unknown: 0 },
        })).toBeUndefined();
    });

    it("normalizes the host's nullable empty list and optional warnings", async () => {
        const routeOnly = { status: "complete", route: { status: "transferred" }, waypointResults: null, waypointCounts: { requested: 0, transferred: 0, skipped: 0, unknown: 0 } };
        const f = async () => Response.json({ ok: true, result: routeOnly });
        expect(await sendTrailToPlugin({ ...request, includeWaypoints: false }, f)).toEqual({ ...routeOnly, waypointResults: [], warnings: [] });
    });
});
