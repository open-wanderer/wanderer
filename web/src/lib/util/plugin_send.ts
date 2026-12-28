import type { PluginProvider } from "#lib/models/plugin_provider.ts";
import type { TrailSendRequest, TrailSendResult } from "#lib/models/plugin_send.ts";
import { externalHttpUrl } from "#lib/stores/plugin_store.ts";
import { z } from "zod";

export function trailSendRequest(
    plugin: Pick<PluginProvider, "id" | "send">,
    trailId: string,
    share?: string,
    includeWaypoints = false,
): TrailSendRequest {
    return {
        pluginId: plugin.id,
        trailId,
        ...(share ? { share } : {}),
        // V2 strips waypoints embedded in the source GPX even for route-only.
        ...(plugin.send?.protocol === "v2"
            ? { protocol: "v2", includeWaypoints: plugin.send.waypoints && includeWaypoints }
            : {}),
    };
}

const itemStatus = z.enum(["transferred", "not_transferred", "unknown"]);
const component = z.object({ status: itemStatus, reason: z.string().optional() });
const count = z.number().int().nonnegative();
const trailSendResultSchema = z.object({
    status: z.enum(["complete", "partial", "failed", "unknown"]),
    route: component,
    waypointResults: z.array(component.extend({ id: z.string().min(1) })).nullable(),
    waypointCounts: z.object({ requested: count, transferred: count, skipped: count, unknown: count }),
    warnings: z.array(z.string()).nullish(),
    remoteResource: z.object({ id: z.string().optional(), url: z.unknown().optional() }).optional(),
});

// Invalid acknowledgements cannot prove that a transfer succeeded or failed.
export function parseTrailSendResult(value: unknown): TrailSendResult | undefined {
    const parsed = trailSendResultSchema.safeParse(value);
    if (!parsed.success) return undefined;

    const { status, route, waypointCounts, remoteResource } = parsed.data;
    const waypointResults = parsed.data.waypointResults ?? [];
    const actual = { transferred: 0, skipped: 0, unknown: 0 };
    const ids = new Set<string>();
    for (const waypoint of waypointResults) {
        if (ids.has(waypoint.id)) return undefined;
        ids.add(waypoint.id);
        actual[waypoint.status === "not_transferred" ? "skipped" : waypoint.status]++;
    }
    if (waypointCounts.requested !== ids.size ||
        actual.transferred !== waypointCounts.transferred ||
        actual.skipped !== waypointCounts.skipped ||
        actual.unknown !== waypointCounts.unknown) return undefined;
    if (status === "complete" && (route.status !== "transferred" || actual.transferred !== ids.size)) return undefined;
    if (status === "partial" && route.status !== "transferred") return undefined;
    if (status === "failed" && (route.status !== "not_transferred" || actual.transferred || actual.unknown)) {
        return undefined;
    }

    return {
        status, route, waypointResults, waypointCounts,
        warnings: parsed.data.warnings ?? [],
        ...(remoteResource ? { remoteResource: { id: remoteResource.id, url: externalHttpUrl(remoteResource.url) } } : {}),
    };
}

function routeOnlyResult(status: "complete" | "failed" | "unknown", reason?: string): TrailSendResult {
    return {
        status,
        route: {
            status: status === "complete" ? "transferred" : status === "failed" ? "not_transferred" : "unknown",
            ...(reason ? { reason } : {}),
        },
        waypointResults: [],
        waypointCounts: { requested: 0, transferred: 0, skipped: 0, unknown: 0 },
        warnings: [],
    };
}

const sendErrorSchema = z.object({
    data: z.object({ operation: z.object({ code: z.string() }) }),
});
const preflightReasonKeys = new Map([
    ["plugin_instance_unavailable", "trail-send-warning-instance-unavailable"],
    ["send_gpx_unusable", "trail-send-warning-gpx-unusable"],
    ["send_gpx_missing", "trail-send-warning-gpx-missing"],
    ["send_gpx_invalid", "trail-send-warning-gpx-invalid"],
    ["send_gpx_too_large", "trail-send-warning-gpx-too-large"],
    ["send_auth_unavailable", "trail-send-warning-auth-unavailable"],
    ["send_runtime_unavailable", "trail-send-warning-runtime-unavailable"],
    ["send_input_changed", "trail-send-warning-input-changed"],
    ["send_input_too_large", "trail-send-warning-input-too-large"],
]);

export function preflightReasonKey(code: string) {
    return preflightReasonKeys.get(code);
}

const sendEnvelope = z.object({ ok: z.boolean(), result: z.unknown().optional() });

export async function sendTrailToPlugin(
    request: TrailSendRequest,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
): Promise<TrailSendResult> {
    try {
        const response = await f("/api/v1/plugin-system/trail-send", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify(request),
            redirect: "error",
        });
        if (!response.ok) {
            if (response.status === 400 || response.status === 409) {
                const parsed = sendErrorSchema.safeParse(await response.json().catch(() => undefined));
                if (parsed.success) {
                    const { code } = parsed.data.data.operation;
                    if (response.status === 409 ? code === "plugin_instance_busy" : preflightReasonKeys.has(code)) {
                        return routeOnlyResult("failed", code);
                    }
                }
            }
            // Only known preflight errors prove no upload. In particular, v1
            // also uses 400 for provider errors, including possible mutations.
            if ([401, 403, 404].includes(response.status) || (response.status === 400 && request.protocol === "v2")) {
                return routeOnlyResult("failed");
            }
            return routeOnlyResult("unknown");
        }
        const { ok, result } = sendEnvelope.parse(await response.json());
        if (request.protocol !== "v2") {
            return routeOnlyResult(ok ? "complete" : "unknown");
        }
        const receipt = parseTrailSendResult(result);
        if (receipt && ok === (receipt.status === "complete") &&
            (request.includeWaypoints || receipt.waypointCounts.requested === 0)) {
            return receipt;
        }
    } catch {
        // Do not repeat the POST: it may already have created the target route.
    }
    return routeOnlyResult("unknown");
}
