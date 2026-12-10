import { assetResponseJson as json } from "#lib/server/asset_response_json.ts";
import { committedAssetResponseError } from "#lib/server/committed_asset_response.ts";
import { RecordIdValueSchema } from "#lib/models/api/base_schema.ts";
import { TrailUpdateSchema } from '#lib/models/api/trail_schema.ts';
import { completeRequiredTrailPhotos, completeTrailAssetExpands } from "#lib/server/trail_asset_pagination.ts";
import { completeRequiredTrailWaypoints } from "#lib/server/trail_export_response.ts";
import { assetInventoryUnavailable, withPhotoInventoryDeadline } from "#lib/server/trail_inventory_read.ts";
import { enrichTrailResponse, trailPhotoExpand, withPhotoInventoryExpandParams, withTrailAssetExpandParams, withTrailAssetExpands } from "#lib/server/trail_response_util.ts";
import type { Trail } from "#lib/models/trail.ts";
import { Collection, handleError, remove, update } from "#lib/util/api_util.ts";
import { type RequestEvent } from "@sveltejs/kit";
import { acceptsActivityPub, activityPubObject } from "#lib/server/activitypub_objects.ts";
import { ClientResponseError } from "pocketbase";

const photoInventoryHeaders = { Vary: "Accept", "Cache-Control": "no-store" };

/**
 * @swagger
 * /api/v1/trail/{id}:
 *   get:
 *     summary: Get trail
 *     description: Retrieves a trail by ID. Requested empty waypoint and summit log relations are explicit only after a successful check.
 *     tags:
 *       - Trails
 *     parameters:
 *       - in: path
 *         name: id
 *         required: true
 *         schema:
 *           type: string
 *       - in: query
 *         name: expand
 *         schema:
 *           type: string
 *       - in: query
 *         name: share
 *         schema:
 *           type: string
 *       - in: query
 *         name: photoInventory
 *         description: >
 *           Use `required` for explicit photo lists for the stored trail and all authorized waypoints.
 *           Use `export` for direct trail photos only, with normal handle resolution and the fixed
 *           waypoint and summit-log metadata expansions needed by a single-trail ZIP.
 *           Neither mode includes child summit-log photos in the required inventory.
 *           Inventories include records continuously visible during the read; they are not atomic
 *           snapshots. An authorized asset can be listed even when its file returns 404, including
 *           a known local copy without a stored filename. Neither mode supports a fields projection.
 *         schema:
 *           type: string
 *           enum: [required, export]
 *     responses:
 *       200:
 *         headers:
 *           X-Wanderer-Photo-Inventory:
 *             description: Only present when the requested inventory is confirmed. A confirmed empty photo list is an empty array; `required` also confirms the waypoint list.
 *             schema:
 *               type: string
 *               enum: [complete]
 *         description: Trail
 *       403:
 *         description: Trail access denied. A denied well-formed share includes data.share.code federated_share_denied.
 *       404:
 *         description: Not Found
 *       500:
 *         description: Internal Server Error
 *       400:
 *         description: Incompatible fields projection for a required photo inventory (`message` is `photo_inventory_incompatible_fields`).
 *       503:
 *         description: Required photo or waypoint inventory is unavailable (`message` is `asset_inventory_unavailable`).
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/Error'
 */
export async function GET(event: RequestEvent) {
    const { url, params } = event;

    if (acceptsActivityPub(event.request)) {
        return activityPubObject(event, `/api/v1/activitypub/trail/${params.id}`);
    }
    if (url.searchParams.get("photoInventory") === "required") return getRequiredPhotoInventory(event);

    const directPhotoExport = url.searchParams.get("photoInventory") === "export";
    if (directPhotoExport && url.searchParams.has("fields")) {
        return json({ message: "photo_inventory_incompatible_fields" }, { status: 400, headers: photoInventoryHeaders });
    }

    try {
        const searchParams = directPhotoExport ? photoExportQuery(url.searchParams) : withTrailAssetExpandParams(url.searchParams);
        const trail: Trail = await event.locals.pb.send(`/remote/trail/${params.id}?` + searchParams, {
            method: "GET",
            fetch: event.fetch,
        })

        if (directPhotoExport) return completeExportPhotoInventory(event, trail);

        await completeTrailAssetExpands(event, [trail]);
        await enrichRecord(trail, url.searchParams.get("share") ?? undefined);
        trail.expand?.waypoints_via_trail?.sort((a, b) => (a.distance_from_start ?? 0) - (b.distance_from_start ?? 0))
        return json(trail, { headers: { vary: "Accept" } })
    } catch (e: any) {
        const response = handleError(e);
        if (directPhotoExport) {
            for (const [name, value] of Object.entries(photoInventoryHeaders)) response.headers.set(name, value);
        }
        return response;
    }
}

function photoExportQuery(params: URLSearchParams): URLSearchParams {
    // Children contribute metadata to the ZIP, not photo files. Use the
    // ordinary authorized parent resolver without loading child photo expands.
    const query = new URLSearchParams({ expand: `waypoints_via_trail,summit_logs_via_trail,${trailPhotoExpand}` });
    for (const key of ["handle", "share"]) {
        const value = params.get(key);
        if (value !== null) query.set(key, value);
    }
    return query;
}

async function completeExportPhotoInventory(event: RequestEvent, trail: Trail): Promise<Response> {
    try {
        // A handle can resolve an origin ID to a different, stored ID. Scope
        // the proof to the record returned by the authorized parent read.
        if (!RecordIdValueSchema.safeParse(trail?.id).success ||
            (!event.url.searchParams.get("handle") && trail.id !== event.params.id)) {
            throw new Error("Invalid trail inventory target");
        }
        await withPhotoInventoryDeadline(event, (inventory) => completeRequiredTrailPhotos(event, [trail], inventory));
        enrichTrailResponse(trail, {
            share: event.url.searchParams.get("share") ?? undefined, verifiedPhotoInventory: "trail",
        });
        return json(trail, { headers: { ...photoInventoryHeaders, "X-Wanderer-Photo-Inventory": "complete" } });
    } catch {
        return assetInventoryUnavailable(photoInventoryHeaders);
    }
}

async function getRequiredPhotoInventory(event: RequestEvent): Promise<Response> {
    const headers = photoInventoryHeaders;
    if (event.url.searchParams.has("fields")) {
        return json({ message: "photo_inventory_incompatible_fields" }, { status: 400, headers });
    }
    const query = withPhotoInventoryExpandParams(event.url.searchParams);
    query.delete("photoInventory");
    // Read the stored record under the normal view rule, without resolving a
    // remote handle or triggering a shared-cache sync.
    query.delete("handle");
    try {
        return await withPhotoInventoryDeadline(event, async (inventory) => {
            let trail: Trail;
            try {
                trail = await event.locals.pb.send<Trail>(`/remote/trail/${event.params.id}?${query}`, {
                    method: "GET", ...inventory, requestKey: null,
                });
            } catch (error) {
                // Preserve the parent record's access/not-found response. A
                // denied inventory proof after a successful parent read is 503.
                if (error instanceof ClientResponseError && [401, 403, 404].includes(error.status)) {
                    const response = handleError(error);
                    for (const [name, value] of Object.entries(headers)) response.headers.set(name, value);
                    return response;
                }
                throw error;
            }
            if (!trail?.id || trail.id !== event.params.id) throw new Error("Invalid trail inventory target");
            await completeRequiredTrailWaypoints(event, trail, inventory);
            await completeRequiredTrailPhotos(event, [trail], inventory, true);
            enrichTrailResponse(trail, {
                share: event.url.searchParams.get("share") ?? undefined, verifiedPhotoInventory: "trail-and-waypoints",
            });
            return json(trail, { headers: { ...headers, "X-Wanderer-Photo-Inventory": "complete" } });
        });
    } catch {
        return assetInventoryUnavailable(headers);
    }
}

/**
 * @swagger
 * /api/v1/trail/{id}:
 *   post:
 *     summary: Update a trail
 *     tags: [Trails]
 *     parameters:
 *       - in: path
 *         name: id
 *         required: true
 *         schema:
 *           type: string
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             allOf:
 *               - $ref: '#/components/schemas/TrailUpdateInput'
 *               - type: object
 *                 required: [name]
 *     responses:
 *       200:
 *         description: Updated trail
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/Trail'
 *       400:
 *         description: Invalid input or `trail_photos_form_field_removed` when photo modifier keys are present. A plain `photos` key is ignored. Save photos through PUT /api/v1/assets.
 *       401:
 *         description: Authentication required
 *       403:
 *         description: Trail update is not allowed
 *       404:
 *         description: Trail not found
 *       500:
 *         description: Save or response refresh failed; detail.recordCommitted and detail.savedRecord identify an already persisted trail.
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/Error'
 */
export async function POST(event: RequestEvent) {
    let committedRecord: Trail | undefined;
    try {
        const r = await update<Trail>(event, TrailUpdateSchema, Collection.trails, withTrailAssetExpands({
            expand: event.url.searchParams.get("expand") ?? undefined,
        }))
        committedRecord = r;
        await completeTrailAssetExpands(event, [r]);
        await enrichRecord(r)
        return json(r);
    } catch (e: any) {
        return committedAssetResponseError(e, committedRecord)
    }
}

/**
 * @swagger
 * /api/v1/trail/{id}:
 *   delete:
 *     summary: Delete a trail
 *     tags: [Trails]
 *     parameters:
 *       - in: path
 *         name: id
 *         required: true
 *         schema:
 *           type: string
 *     responses:
 *       200:
 *         description: Deleted trail
 *       401:
 *         description: Authentication required
 *       403:
 *         description: Trail deletion is not allowed
 *       404:
 *         description: Trail not found
 */
export async function DELETE(event: RequestEvent) {
    try {
        const r = await remove(event, Collection.trails)
        return json(r);
    } catch (e: any) {
        return handleError(e)
    }
}



async function enrichRecord(r: Trail, share?: string) {
    enrichTrailResponse(r, { share });
}
