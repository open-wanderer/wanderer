import type { Server } from "../models/server";

const LIST_URL = "https://open-wanderer.github.io/servers/server/servers.json";
const MAX_AGE_MS = 10 * 60 * 1000;
const RETRY_AFTER_MS = 60 * 1000;

/** Where operators add or update their server. */
export const ADD_SERVER_URL = "https://github.com/open-wanderer/servers/issues/new?template=add_server.yml";

let cached: Server[] | null = null;
let refreshAt = 0;
let pending: Promise<void> | null = null;

async function refresh(): Promise<void> {
    try {
        const response = await fetch(LIST_URL, { signal: AbortSignal.timeout(5000) });
        if (!response.ok) throw new Error(`Server list answered with ${response.status}`);
        const servers = await response.json();
        if (!Array.isArray(servers)) throw new Error("Server list is not an array");
        cached = servers;
        refreshAt = Date.now() + MAX_AGE_MS;
    } catch (error) {
        console.warn("Loading the server list failed", error);
        refreshAt = Date.now() + RETRY_AFTER_MS;
    }
}

/** The listed servers, or null if they could not be loaded yet. */
export async function getServers(): Promise<Server[] | null> {
    if (Date.now() >= refreshAt) {
        pending ??= refresh().finally(() => {
            pending = null;
        });
        // A copy that is already there is shown right away.
        if (!cached) await pending;
    }
    return cached;
}
