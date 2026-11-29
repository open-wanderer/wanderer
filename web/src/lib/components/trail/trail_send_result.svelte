<script lang="ts">
    import type { TrailSendResult } from "#lib/models/plugin_send.ts";
    import { onMount } from "svelte";
    import { _ } from "svelte-i18n";

    let { result, pluginName, requestedWaypoints, waypointNames }: {
        result: TrailSendResult;
        pluginName: string;
        requestedWaypoints: boolean;
        waypointNames: ReadonlyMap<string, string>;
    } = $props();

    const statusId = $props.id();
    let announcement: HTMLDivElement;

    export function focusIfOpen() {
        if (announcement?.closest("dialog")?.open) announcement.focus();
    }

    onMount(focusIfOpen);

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
            case "plugin_instance_unavailable": return "trail-send-warning-instance-unavailable";
            case "send_gpx_unusable": return "trail-send-warning-gpx-unusable";
            case "send_gpx_missing": return "trail-send-warning-gpx-missing";
            case "send_gpx_invalid": return "trail-send-warning-gpx-invalid";
            case "send_gpx_too_large": return "trail-send-warning-gpx-too-large";
            case "send_auth_unavailable": return "trail-send-warning-auth-unavailable";
            case "send_runtime_unavailable": return "trail-send-warning-runtime-unavailable";
            case "send_input_changed": return "trail-send-warning-input-changed";
            case "transfer_timeout": return "trail-send-warning-timeout";
            case "provider_request_rejected": return "trail-send-warning-rejected";
            case "provider_request_failed": return "trail-send-warning-connection";
            case "invalid_provider_response": return "trail-send-warning-invalid-response";
            default: return "trail-send-warning-other";
        }
    }

    let reasons = $derived([...new Set([
        ...result.warnings,
        ...(result.route.reason ? [result.route.reason] : []),
        ...result.waypointResults.flatMap((waypoint) => waypoint.reason ? [waypoint.reason] : []),
    ].map(reasonKey))]);
</script>

<div class="space-y-3" role="status" aria-live="polite" aria-labelledby={statusId} tabindex="-1" bind:this={announcement}>
    <p id={statusId} class="font-semibold">{$_(`trail-send-result-${result.status}`, { values: { plugin: pluginName } })}</p>
    <p>{$_(`trail-send-route-${result.route.status}`)}</p>
    {#if result.waypointCounts.requested > 0}
        <p>{$_("trail-send-waypoint-counts", { values: { ...result.waypointCounts } })}</p>
        {#if result.status !== "complete"}
            <ul class="space-y-1 text-sm">
                {#each result.waypointResults.filter((waypoint) => waypoint.status !== "transferred") as waypoint (waypoint.id)}
                    <li>{waypointNames.get(waypoint.id) ?? $_("trail-send-waypoint-name-unavailable")}: {$_(`trail-send-waypoint-${waypoint.status}`)}</li>
                {/each}
            </ul>
        {/if}
    {:else if requestedWaypoints && result.status === "complete"}
        <p>{$_("trail-send-no-waypoints")}</p>
    {/if}
    {#if result.status === "partial" || result.status === "unknown"}
        <p class="text-sm">{$_("trail-send-check-destination")}</p>
    {/if}
    {#if reasons.length > 0}
        <ul class="list-disc pl-5 text-sm">{#each reasons as reason}<li>{$_(reason)}</li>{/each}</ul>
    {/if}
    {#if result.remoteResource?.url}
        <a class="link" href={result.remoteResource.url} target="_blank" rel="noopener noreferrer">{$_("trail-send-open-remote")}</a>
    {/if}
</div>
