export interface PluginSendSupport {
    protocol: "v1" | "v2";
    waypoints: boolean;
}

export interface TrailSendRequest {
    pluginId: string;
    trailId: string;
    share?: string;
    protocol?: "v2";
    includeWaypoints?: boolean;
}

export type TrailSendItemStatus = "transferred" | "not_transferred" | "unknown";

export interface TrailSendResult {
    status: "complete" | "partial" | "failed" | "unknown";
    remoteResource?: { id?: string; url?: string };
    route: { status: TrailSendItemStatus; reason?: string };
    waypointResults: { id: string; status: TrailSendItemStatus; reason?: string }[];
    waypointCounts: {
        requested: number;
        transferred: number;
        skipped: number;
        unknown: number;
    };
    warnings: string[];
}
