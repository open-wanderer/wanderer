import type { PluginSendSupport } from "#lib/models/plugin_send.ts";

export interface PluginSystemCapability {
    name: string;
    version: string;
    export: string;
    requiredHostFunctions?: string[];
    job?: string;
    supports?: { waypoints?: Record<string, never> };
}

export interface PluginSystemManifest {
    manifestVersion: string;
    id: string;
    type: "trails";
    name: string;
    displayName?: string;
    description?: string;
    icon?: string;
    iconDark?: string;
    version: string;
    runtime: {
        type: string;
        entrypoint: string;
    };
    capabilities: PluginSystemCapability[];
    auth?: Record<string, unknown>;
    permissions?: Record<string, unknown>;
    configSchema?: unknown[];
    hostConfig?: Record<string, unknown>;
    metadata?: Record<string, unknown>;
}

export interface PluginSystemPlugin {
    id: string;
    type: "trails";
    name: string;
    displayName?: string;
    description?: string;
    icon?: string;
    iconDark?: string;
    version: string;
    runtime: string;
    capabilities: string[];
    send?: PluginSendSupport;
    status: "available" | "disabled" | "error";
    setupErrorCode?: string;
    error?: string;
    manifest: PluginSystemManifest;
}
