import PocketBase from "pocketbase";
import { ASSET_INVENTORY_UNAVAILABLE } from "#lib/models/asset.ts";
import type { Trail } from "#lib/models/trail.ts";
import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
import { APIError } from "#lib/util/api_util.ts";
import { fetchGPX } from "./trail_store";

// Export-only data must not replace the full trail used by the current view.
export async function trailForPhotoExport(candidate: Trail, share?: string, request: typeof fetch = fetch): Promise<Trail> {
    const unavailable = () => new APIError(503, ASSET_INVENTORY_UNAVAILABLE);
    if (!candidate.id) throw unavailable();
    const handle = candidate.expand?.author ? handleFromRecordWithIRI(candidate) : undefined;
    const query = new URLSearchParams({
        photoInventory: "export",
        ...(handle ? { handle } : {}),
        ...(share ? { share } : {}),
    });
    const response = await request(`/api/v1/trail/${candidate.id}?${query}`);
    if (!response.ok) {
        const body = await response.json();
        throw new APIError(response.status, body.message, body.detail ?? body.data);
    }
    // An older or incomplete response is not proof of an empty gallery.
    if (response.headers.get("X-Wanderer-Photo-Inventory") !== "complete") throw unavailable();
    const trail: Trail | undefined = await response.json().catch(() => undefined);
    if (!Array.isArray(trail?.photos) || trail.photos.some((photo) => typeof photo !== "string" || !photo)) {
        throw unavailable();
    }

    const expand = trail.expand ??= {};
    expand.gpx_data = await fetchGPX(trail, request);
    if (trail.gpx && !expand.gpx_data) throw new Error("Trail has no GPX data");
    expand.waypoints_via_trail ??= [];
    expand.summit_logs_via_trail?.sort((a, b) => Date.parse(a.date) - Date.parse(b.date));
    return trail;
}

// Keep the account export scoped to its owner and hold only one response page.
export async function* ownedTrailExportPages(actor: string, photos: boolean, request: typeof fetch = fetch): AsyncGenerator<Trail[]> {
    const filter = new PocketBase().filter("author = {:actor}", { actor });
    const expand = ["author", "category", "subcategory", "subcategory.category", "waypoints_via_trail", "summit_logs_via_trail", "tags"];
    if (photos) expand.push("trail_assets_via_trail.asset");
    for (let page = 1; ; page++) {
        const response = await request("/api/v1/trail?" + new URLSearchParams({ export: "owned", page: String(page), perPage: "100", sort: "id", filter, expand: expand.join(","), photos: String(photos) }));
        const body = await response.json();
        if (!response.ok) throw new APIError(response.status, body.message, body.detail);
        yield body.items;
        if (body.items.length < 100 || (body.totalPages && page >= body.totalPages)) return;
    }
}
