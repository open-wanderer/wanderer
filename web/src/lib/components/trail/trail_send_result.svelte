<script lang="ts">
    import type { TrailSendResult } from "#lib/models/plugin_send.ts";
    import { _ } from "svelte-i18n";

    let { result, pluginName, waypointNames }: {
        result: TrailSendResult;
        pluginName: string;
        waypointNames: ReadonlyMap<string, string>;
    } = $props();

    function reasonKey(code: string): string {
        switch (code) {
            case "waypoint_icon_generic": return "trail-send-warning-generic-icon";
            case "waypoint_off_route": return "trail-send-warning-off-route";
            case "waypoint_elevation_not_supported": return "trail-send-warning-elevation";
            case "authentication_failed": return "trail-send-warning-authentication";
            case "plugin_instance_busy": return "trail-send-warning-busy";
            case "transfer_timeout": return "trail-send-warning-timeout";
            case "provider_request_rejected": return "trail-send-warning-rejected";
            case "provider_request_failed": return "trail-send-warning-connection";
            default: return "trail-send-warning-other";
        }
    }

    let reasons = $derived([...new Set([
        ...result.warnings,
        ...(result.route.reason ? [result.route.reason] : []),
        ...result.waypointResults.flatMap((waypoint) => waypoint.reason ? [waypoint.reason] : []),
    ].map(reasonKey))]);
</script>

<div class="space-y-3" role="status" aria-live="polite">
    <p class="font-semibold">{$_(`trail-send-result-${result.status}`, { values: { plugin: pluginName } })}</p>
    <p>{$_(`trail-send-route-${result.route.status}`)}</p>
    {#if result.waypointCounts.requested > 0}
        <p>{$_("trail-send-waypoint-counts", { values: { ...result.waypointCounts } })}</p>
        {#if result.status !== "complete"}
            <ul class="space-y-1 text-sm">
                {#each result.waypointResults.filter((waypoint) => waypoint.status !== "transferred") as waypoint (waypoint.id)}
                    <li>{waypointNames.get(waypoint.id) ?? $_("trail-send-unnamed-waypoint")}: {$_(`trail-send-waypoint-${waypoint.status}`)}</li>
                {/each}
            </ul>
        {/if}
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
