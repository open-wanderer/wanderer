import type { Trail } from "#lib/models/trail.ts";
import type { Waypoint } from "#lib/models/waypoint.ts";
import { readAuthorizedInventory, type InventoryRead } from "#lib/server/trail_inventory_read.ts";
import type { RequestEvent } from "@sveltejs/kit";

// An export must have complete child data before trail2gpx runs. PocketBase
// omits empty backrelations and truncates saturated ones; prove/fill them
// through authorized child queries without requesting any photo assets.
export async function completeOwnerExportChildren(event: RequestEvent, trails: Trail[]): Promise<void> {
    for (const [relation, collection] of [
        ["waypoints_via_trail", "waypoints"],
        ["summit_logs_via_trail", "summit_logs"],
    ] as const) {
        const missing = trails.filter((trail) => trail.id && (
            !Array.isArray(trail.expand?.[relation]) || (trail.expand?.[relation]?.length ?? 0) >= 1000
        ));
        if (!missing.length) continue;
        const params = Object.fromEntries(missing.map((trail, index) => [`id${index}`, trail.id]));
        const children = await event.locals.pb.collection(collection).getFullList({
            batch: 500,
            filter: event.locals.pb.filter(missing.map((_, index) => `trail = {:id${index}}`).join(" || "), params),
            sort: "id", fetch: event.fetch, requestKey: null,
        });
        const byTrail = new Map<string, typeof children>();
        for (const child of children) {
            const group = byTrail.get(child.trail) ?? [];
            group.push(child);
            byTrail.set(child.trail, group);
        }
        for (const trail of missing) {
            trail.expand ??= {};
            trail.expand[relation] = (byTrail.get(trail.id!) ?? []) as never;
        }
    }
}

// For an offline update, complete only the authorized waypoints. Keep the
// caller's other requested nested waypoint expansions, and save any already
// advertised photo links so the strict asset read can verify them too.
export async function completeRequiredTrailWaypoints(event: RequestEvent, trail: Trail, inventory: InventoryRead): Promise<void> {
    const relation = "waypoints_via_trail";
    const expand = trail.expand ??= {};
    if (typeof expand !== "object" || Array.isArray(expand)) throw new Error("Invalid trail expansion");
    const advertised = expand[relation];
    const nested = (event.url.searchParams.get("expand") ?? "").split(",").map((path) => path.trim())
        .filter((path) => path.startsWith(`${relation}.`))
        .map((path) => path.slice(relation.length + 1))
        .filter((path) => path !== "waypoint_assets_via_waypoint" && !path.startsWith("waypoint_assets_via_waypoint."));
    const waypoints = await readAuthorizedInventory<Waypoint>(event, "waypoints", {
        filter: event.locals.pb.filter("trail = {:id}", { id: trail.id }),
        expand: nested.join(",") || undefined,
    }, inventory);
    if (waypoints.some((waypoint) => waypoint.trail !== trail.id || !Number.isFinite(waypoint.lat) || !Number.isFinite(waypoint.lon))) {
        throw new Error("Invalid waypoint inventory");
    }
    if (advertised !== undefined) {
        if (!Array.isArray(advertised)) throw new Error("Invalid waypoint expansion");
        const byId = new Map(waypoints.map((point) => [point.id, point]));
        for (const previous of advertised) {
            const point = byId.get(previous?.id);
            if (!point || previous?.trail !== trail.id) throw new Error("Advertised waypoint unavailable");
            if (previous.expand?.waypoint_assets_via_waypoint !== undefined) {
                (point.expand ??= {}).waypoint_assets_via_waypoint = previous.expand.waypoint_assets_via_waypoint;
            }
        }
    }
    expand[relation] = waypoints;
}
