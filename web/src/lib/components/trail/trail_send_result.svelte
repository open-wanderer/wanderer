<script lang="ts">
    import type { TrailSendResult } from "#lib/models/plugin_send.ts";
    import { preflightReasonKey } from "#lib/util/plugin_send.ts";
    import { _ } from "svelte-i18n";

    let { id, result, pluginName, requestedWaypoints, waypointNames }: {
        id: string;
        result: TrailSendResult;
        pluginName: string;
        requestedWaypoints: boolean;
        waypointNames: ReadonlyMap<string, string>;
    } = $props();

    const statusId = $props.id();

    function reasonKey(code: string): string {
        switch (code) {
            case "waypoint_icon_generic": return "trail-send-warning-generic-icon";
            case "waypoint_off_route": return "trail-send-warning-off-route";
            case "waypoint_elevation_not_supported": return "trail-send-warning-elevation";
            case "waypoint_not_confirmed": return "trail-send-warning-waypoint-not-confirmed";
            case "existing_waypoint_changed": return "trail-send-warning-existing-waypoint-changed";
            case "waypoints_pending":
            case "waypoints_not_confirmed": return "trail-send-warning-waypoints-unconfirmed";
            case "upload_id_missing": return "trail-send-warning-upload-id-missing";
            case "upload_not_confirmed": return "trail-send-warning-upload-unconfirmed";
            case "route_geometry_missing":
            case "invalid_route_geometry": return "trail-send-warning-route-geometry-unusable";
            case "connection_changed": return "trail-send-warning-connection-changed";
            case "authentication_failed": return "trail-send-warning-authentication";
            case "plugin_instance_busy": return "trail-send-warning-busy";
            case "waypoint_readback_too_large": return "trail-send-warning-waypoint-readback-too-large";
            case "transfer_limit_exceeded": return "trail-send-warning-transfer-limit";
            case "transfer_timeout": return "trail-send-warning-timeout";
            case "provider_request_rejected": return "trail-send-warning-rejected";
            case "provider_request_failed": return "trail-send-warning-connection";
            case "invalid_provider_response": return "trail-send-warning-invalid-response";
            default: return preflightReasonKey(code) ?? "trail-send-warning-other";
        }
    }

    let reasons = $derived([...new Set([
        ...result.warnings,
        ...(result.route.reason ? [result.route.reason] : []),
    ].map(reasonKey))]);
    let notedWaypoints = $derived(result.waypointResults.filter(
        (waypoint) => waypoint.status !== "transferred" || waypoint.reason,
    ));
    // Keep the receipt intact, but don't repeat the same pre-upload refusal
    // for every waypoint when the totals already describe all of them.
    let summarizeSizeRefusal = $derived(result.status === "failed" &&
        result.route.status === "not_transferred" && result.route.reason === "waypoint_readback_too_large" &&
        result.waypointResults.every((point) => point.status === "not_transferred" &&
            (!point.reason || point.reason === result.route.reason)));
</script>

<div {id} class="space-y-2 rounded-lg border border-input-border p-3 text-sm" role="status" aria-live="polite" aria-labelledby={statusId} tabindex="-1">
    <div id={`${id}-details`} class="space-y-2">
        <p id={statusId} class="font-semibold">{$_(`trail-send-result-${result.status}`, { values: { plugin: pluginName } })}</p>
        {#if result.status !== "complete"}
            <p>{$_(`trail-send-route-${result.route.status}`)}</p>
        {/if}
        {#if result.waypointCounts.requested > 0}
            <p>{$_("trail-send-waypoint-counts", { values: { ...result.waypointCounts } })}</p>
            {#if !summarizeSizeRefusal && notedWaypoints.length > 0}
                <ul class="space-y-1 text-sm">
                    {#each notedWaypoints as waypoint (waypoint.id)}
                        <li>
                            <span class="font-medium">{waypointNames.get(waypoint.id) ?? $_("trail-send-waypoint-name-unavailable")}:</span>
                            {#if waypoint.status !== "transferred"}
                                {$_(`trail-send-waypoint-${waypoint.status}`)}
                            {/if}
                            {#if waypoint.reason && (waypoint.status === "transferred" || !reasons.includes(reasonKey(waypoint.reason)))}
                                <span class="block">{$_(reasonKey(waypoint.reason))}</span>
                            {/if}
                        </li>
                    {/each}
                </ul>
            {/if}
        {:else if requestedWaypoints && result.status === "complete"}
            <p>{$_("trail-send-no-waypoints")}</p>
        {/if}
        {#if result.status === "partial" || result.status === "unknown"}
            <p>{$_("trail-send-check-destination")}</p>
        {/if}
        {#if reasons.length > 0}
            <ul class="list-disc pl-5">{#each reasons as reason}<li>{$_(reason)}</li>{/each}</ul>
        {:else if result.status === "failed"}
            <p>{$_("trail-send-failed-hint")}</p>
        {/if}
    </div>
    {#if result.remoteResource?.url}
        <a class="underline underline-offset-2" href={result.remoteResource.url} target="_blank" rel="noopener noreferrer">{$_("trail-send-open-remote")}</a>
    {/if}
</div>
