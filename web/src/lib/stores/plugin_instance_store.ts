import type { PluginInstance } from "#lib/models/plugin_instance.ts";
import { APIError } from "#lib/util/api_util.ts";
import type { ListResult } from "pocketbase";
import { get, writable, type Writable } from "svelte/store";
import { currentUser } from "./user_store";

export const pluginInstances: Writable<PluginInstance[]> = writable([]);

export const SEND_WAYPOINTS_KEY = "sendWaypoints";

export function instanceSendWaypoints(
    instance: PluginInstance | undefined,
    userId: string | undefined,
    pluginId: string,
): boolean | undefined {
    if (!userId || !instance?.id || instance.user !== userId || instance.plugin_id !== pluginId) return;
    const host = instance.config?.host;
    if (!host || typeof host !== "object" || Array.isArray(host)) return;
    const value = (host as Record<string, unknown>)[SEND_WAYPOINTS_KEY];
    return typeof value === "boolean" ? value : undefined;
}

export async function plugin_instances_index(
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const r = await f("/api/v1/plugin-instance?perPage=-1", {
        method: "GET",
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    const fetchedInstances: ListResult<PluginInstance> = await r.json();
    pluginInstances.set(fetchedInstances.items);

    return fetchedInstances.items;
}

export async function plugin_instances_create(
    instance: Partial<PluginInstance>,
) {
    const user = get(currentUser);
    if (!user) {
        throw Error("Unauthenticated");
    }

    const r = await fetch("/api/v1/plugin-instance", {
        method: "PUT",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            ...instance,
            user: user.id,
        }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    return (await r.json()) as PluginInstance;
}

export async function readScopedPluginInstance(
    target: { id: string; user: string; plugin_id: string },
): Promise<PluginInstance> {
    if (get(currentUser)?.id !== target.user) throw Error("Plugin instance owner changed");
    const r = await fetch("/api/v1/plugin-instance/" + target.id, { cache: "no-store" });
    if (!r.ok) throw new APIError(r.status, r.statusText);
    const instance: PluginInstance = await r.json();
    if (get(currentUser)?.id !== target.user || instance.id !== target.id ||
        instance.user !== target.user || instance.plugin_id !== target.plugin_id) {
        throw Error("Plugin instance scope changed");
    }
    return instance;
}

export async function plugin_instances_update(
    instance: Partial<PluginInstance>,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    if (!instance.id) {
        throw Error("Plugin instance has no id");
    }

    const r = await f("/api/v1/plugin-instance/" + instance.id, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(instance),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    return (await r.json()) as PluginInstance;
}

export async function plugin_oauth_start(
    data: {
        pluginId: string;
        instanceId?: string;
        authContext?: string;
        redirectUri: string;
    },
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const r = await f("/api/v1/plugin-system/oauth/start", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(data),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    return (await r.json()) as { url: string; state: string; instanceId: string };
}

export async function plugin_auth_validate(
    data: {
        pluginId: string;
        instanceId?: string;
        authContext?: string;
        auth: Record<string, string>;
    },
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const r = await f("/api/v1/plugin-system/auth/validate", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(data),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    return (await r.json()) as { ok: boolean; authContext?: string };
}

export async function plugin_oauth_callback(
    data: { instanceId: string; code: string; state: string },
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const r = await f("/api/v1/plugin-system/oauth/callback", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(data),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    return (await r.json()) as { ok: boolean };
}

export async function plugin_oauth_revoke(
    instanceId: string,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const r = await f("/api/v1/plugin-system/oauth/revoke", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ instanceId }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    return (await r.json()) as { ok: boolean };
}

export async function plugin_sync(
    instanceId: string,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const r = await f("/api/v1/plugin-system/sync", {
        method: "POST",
        body: JSON.stringify({ instanceId }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.data);
    }

    return (await r.json()) as { started: boolean };
}

export async function plugin_category_remap_preview(
    instanceId: string,
    config?: Record<string, unknown>,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const r = await f("/api/v1/plugin-system/category-remap/preview", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ instanceId, config }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    return (await r.json()) as { count: number; backfilledSinceMapping?: number };
}

export async function plugin_category_remap_apply(
    instanceId: string,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch,
) {
    const r = await f("/api/v1/plugin-system/category-remap/apply", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ instanceId }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail);
    }

    return (await r.json()) as { count: number; remapped?: number };
}
