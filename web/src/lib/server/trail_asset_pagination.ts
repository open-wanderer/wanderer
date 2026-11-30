import type { AssetLink } from "#lib/models/asset.ts";
import { RecordIdValueSchema } from "#lib/models/api/base_schema.ts";
import type { Trail } from "#lib/models/trail.ts";
import type { Waypoint } from "#lib/models/waypoint.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import { enrichSummitLogAssetExpands, enrichWaypointAssetExpands } from "#lib/util/asset_link_util.ts";
import { forEachConcurrent } from "#lib/util/concurrency_util.ts";
import { readAuthorizedInventory, type InventoryRead } from "#lib/server/trail_inventory_read.ts";
import type { RequestEvent } from "@sveltejs/kit";

const pocketBaseExpandLimit = 1000;

interface AssetLinkTarget {
    id?: string;
    collection: "trail_assets" | "waypoint_assets" | "summit_log_assets";
    field: "trail" | "waypoint" | "summit_log";
    links?: AssetLink[];
    expandAsset?: boolean;
    replace: (links: AssetLink[]) => void;
}

function trailAssetTarget(trail: Trail): AssetLinkTarget {
    const expand = trail.expand ??= {};
    return {
        id: trail.id, collection: "trail_assets", field: "trail",
        links: expand.trail_assets_via_trail,
        replace: (links) => { expand.trail_assets_via_trail = links; },
    };
}

function waypointAssetTarget(waypoint: Waypoint): AssetLinkTarget {
    const expand = waypoint.expand ??= {};
    return {
        id: waypoint.id, collection: "waypoint_assets", field: "waypoint",
        links: expand.waypoint_assets_via_waypoint,
        replace: (links) => { expand.waypoint_assets_via_waypoint = links; },
    };
}

// PocketBase truncates backrelation expands at 1000 and omits empty ones.
// A missing expand needs an independent authorized query before it can prove
// an empty photo set; saturated relations still need pagination.
export async function completeTrailAssetExpands(event: RequestEvent, trails: Trail[]): Promise<void> {
    const targets: AssetLinkTarget[] = [];
    for (const trail of trails) {
        targets.push(trailAssetTarget(trail));
        const expand = trail.expand!;
        for (const waypoint of expand.waypoints_via_trail ?? []) {
            targets.push(waypointAssetTarget(waypoint));
        }
        for (const log of expand.summit_logs_via_trail ?? []) {
            log.expand ??= {};
            const expand = log.expand;
            targets.push({
                id: log.id, collection: "summit_log_assets", field: "summit_log",
                links: expand.summit_log_assets_via_summit_log,
                replace: (links) => { expand.summit_log_assets_via_summit_log = links; },
            });
        }
    }
    await completeAssetLinkTargets(event, targets);
}

// Strict reads do not rely on the size of an expand: PocketBase applies its
// backrelation cap before the view rule, so a short expand can be truncated too.
export async function completeRequiredTrailPhotos(event: RequestEvent, trails: Trail[], inventory: InventoryRead, includeWaypoints = false): Promise<void> {
    for (const record of includeWaypoints ? [...trails, ...trails.flatMap((trail) => trail.expand?.waypoints_via_trail ?? [])] : trails) {
        if (record.expand != null && (typeof record.expand !== "object" || Array.isArray(record.expand))) {
            throw new Error("Invalid photo inventory expansion");
        }
    }
    const targets = trails.flatMap((trail) => [
        trailAssetTarget(trail),
        ...(includeWaypoints ? (trail.expand?.waypoints_via_trail ?? []).map(waypointAssetTarget) : []),
    ]);
    if (targets.some((target) => typeof target.id !== "string" || !target.id)) throw new Error("Missing photo inventory target");
    await forEachConcurrent(assetLinkQueries(event, targets), 4, async ({ group, filter }) => {
        const { collection, field } = group[0];
        const links = await readAuthorizedInventory<AssetLink>(event, collection, { filter, expand: "asset" }, inventory);
        const byTarget = new Map(group.map((target) => [target.id, [] as AssetLink[]]));
        for (const link of links) {
            const targetLinks = byTarget.get(link[field]);
            if (!targetLinks || !hasResolvedPhoto(link)) throw new Error("Unresolved photo link");
            targetLinks.push(link);
        }
        for (const target of group) {
            const targetLinks = byTarget.get(target.id)!;
            const byId = new Map(targetLinks.map((link) => [link.id, link.asset]));
            // A link already visible to this caller must be resolved, not
            // quietly dropped if a subsequent authorized query omits it.
            if (target.links !== undefined && (!Array.isArray(target.links) || target.links.some(
                (link) => !link?.id || link[field] !== target.id || !byId.has(link.id) || byId.get(link.id) !== link.asset,
            ))) throw new Error("Advertised photo link unavailable");
            target.replace(targetLinks.sort(compareAssetLinks));
        }
    });
}

function hasResolvedPhoto(link: AssetLink): boolean {
    const asset = link.expand?.asset;
    if (!asset || asset.id !== link.asset || !RecordIdValueSchema.safeParse(link.asset).success || asset.type !== "photo" ||
        (asset.storage_mode !== "copy" && asset.storage_mode !== "link_private") || typeof asset.file !== "string") return false;
    // The explicit file field distinguishes a known, unavailable copy from
    // missing metadata. It remains an inventory entry, not a missing link.
    return asset.file === "" || (typeof asset.collectionId === "string" && Boolean(asset.collectionId));
}

// Call this only for requested asset paths. It also handles PocketBase's omitted
// empty backrelations without treating a failed expand as an empty photo set.
export async function completeChildAssetExpands(event: RequestEvent, records: (Waypoint | SummitLog)[], kind: "waypoint" | "summit_log", expandAsset = true): Promise<void> {
    const collection = kind === "waypoint" ? "waypoint_assets" : "summit_log_assets";
    const relation = `${collection}_via_${kind}`;
    await completeAssetLinkTargets(event, records.map((record) => {
        record.expand ??= {};
        const expand = record.expand as unknown as Record<string, AssetLink[] | undefined>;
        return { id: record.id, collection, field: kind, expandAsset, links: expand[relation], replace: (links: AssetLink[]) => { expand[relation] = links; } };
    }));
    if (!expandAsset) return;
    const options = { share: event.url.searchParams.get("share") ?? undefined };
    for (const record of records) {
        const links = (record.expand as unknown as Record<string, AssetLink[] | undefined>)?.[relation];
        if (!links || links.some((link) => !link.expand?.asset)) continue;
        if (kind === "waypoint") enrichWaypointAssetExpands(record as Waypoint, options);
        else enrichSummitLogAssetExpands(record as SummitLog, options);
    }
}

export async function completeChildAssetResponse(event: RequestEvent, record: Waypoint | SummitLog, kind: "waypoint" | "summit_log"): Promise<void> {
    const collection = kind === "waypoint" ? "waypoint_assets" : "summit_log_assets";
    const relation = `${collection}_via_${kind}`;
    const paths = event.url.searchParams.get("expand")?.split(",").map((path) => path.trim()) ?? [];
    const requested = paths.some((path) => path === relation || path.startsWith(relation + "."));
    const expandAsset = paths.some((path) => path === relation + ".asset" || path.startsWith(relation + ".asset."));
    if (!requested) return;
    await completeChildAssetExpands(event, [record], kind, expandAsset);
}

async function completeAssetLinkTargets(event: RequestEvent, targets: AssetLinkTarget[]): Promise<void> {
    for (const target of targets) {
        if (target.links) target.replace([...target.links].sort(compareAssetLinks));
    }
    if (!event.url?.searchParams.has("fields")) {
        await proveMissingAssetLinkTargets(event, targets.filter((target) => target.id && target.links === undefined));
    }
    await forEachConcurrent(targets.filter((target) => target.id && (target.links?.length ?? 0) >= pocketBaseExpandLimit), 4, async (target) => {
        const links = await event.locals.pb.collection(target.collection).getFullList<AssetLink>({
            batch: 500,
            expand: target.expandAsset === false ? undefined : "asset",
            filter: event.locals.pb.filter(`${target.field} = {:id}`, { id: target.id }),
            sort: "+created,+id",
            query: { share: event.url.searchParams.get("share") ?? undefined },
            fetch: event.fetch,
            requestKey: null,
        });
        target.replace(links);
    });
}

function assetLinkQueries(event: RequestEvent, targets: AssetLinkTarget[], bestEffort = false) {
    const groups = new Map<string, AssetLinkTarget[]>();
    for (const target of targets) {
        const key = `${target.collection}:${target.expandAsset !== false}`;
        const group = groups.get(key) ?? [];
        group.push(target);
        groups.set(key, group);
    }
    const encode = (group: AssetLinkTarget[]) => event.locals.pb.filter(
        group.map((target, index) => `${target.field} = {:id${index}}`).join(" || "),
        Object.fromEntries(group.map((target, index) => [`id${index}`, target.id])),
    );
    const queries: { group: AssetLinkTarget[]; filter: string }[] = [];
    for (const targets of groups.values()) {
        try {
            let group: AssetLinkTarget[] = [];
            let filter = "";
            for (const target of targets) {
                const candidate = [...group, target];
                const candidateFilter = encode(candidate);
                if (group.length && candidateFilter.length > 3000) {
                    queries.push({ group, filter });
                    group = [target];
                    filter = encode(group);
                } else {
                    group = candidate;
                    filter = candidateFilter;
                }
            }
            if (group.length) queries.push({ group, filter });
        } catch (error) {
            if (!bestEffort) throw error;
            // An unavailable filter cannot establish an empty relation.
        }
    }
    return queries;
}

async function proveMissingAssetLinkTargets(event: RequestEvent, targets: AssetLinkTarget[]): Promise<void> {
    const queries = assetLinkQueries(event, targets, true);
    await forEachConcurrent(queries, 4, async ({ group, filter }) => {
        const target = group[0];
        try {
            const links = await event.locals.pb.collection(target.collection).getFullList<AssetLink>({
                batch: 500, expand: target.expandAsset === false ? undefined : "asset",
                filter, sort: "+created,+id",
                query: { share: event.url.searchParams.get("share") ?? undefined },
                fetch: event.fetch, requestKey: null,
            });
            const byTarget = new Map<string, AssetLink[]>();
            for (const link of links) {
                const id = link[target.field];
                if (!id) continue;
                const list = byTarget.get(id) ?? [];
                list.push(link);
                byTarget.set(id, list);
            }
            for (const target of group) target.replace((byTarget.get(target.id!) ?? []).sort(compareAssetLinks));
        } catch {
            // Failure or denied access is inconclusive. Keeping the key absent
            // prevents a remote copy from interpreting it as confirmed deletion.
        }
    });
}

function compareAssetLinks(a: AssetLink, b: AssetLink): number {
    return (a.created ?? "").localeCompare(b.created ?? "") || (a.id ?? "").localeCompare(b.id ?? "");
}
