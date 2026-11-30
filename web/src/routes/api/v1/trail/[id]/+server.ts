import { assetResponseJson as json } from "#lib/server/asset_response_json.ts";
import { committedAssetResponseError } from "#lib/server/committed_asset_response.ts";
import { TrailUpdateSchema } from '#lib/models/api/trail_schema.ts';
import { completeRequiredTrailPhotos, completeTrailAssetExpands } from "#lib/server/trail_asset_pagination.ts";
import { completeRequiredTrailWaypoints } from "#lib/server/trail_export_response.ts";
import { assetInventoryUnavailable, withPhotoInventoryDeadline } from "#lib/server/trail_inventory_read.ts";
import { enrichTrailResponse, withPhotoInventoryExpandParams, withTrailAssetExpandParams, withTrailAssetExpands } from "#lib/server/trail_response_util.ts";
import type { Trail } from "#lib/models/trail.ts";
import { Collection, handleError, remove, update } from "#lib/util/api_util.ts";
import { type RequestEvent } from "@sveltejs/kit";
import { acceptsActivityPub, activityPubObject } from "#lib/server/activitypub_objects.ts";
import { ClientResponseError } from "pocketbase";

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
 *           Require explicit photo lists for the stored trail and all authorized waypoints.
 *           The list includes records continuously visible during the read; it is not an atomic
 *           snapshot. An authorized asset can be listed even when its file returns 404, including
 *           a known local copy without a stored filename. Cannot be combined with a fields projection.
 *         schema:
 *           type: string
 *           enum: [required]
 *     responses:
 *       200:
 *         headers:
 *           X-Wanderer-Photo-Inventory:
 *             description: Only present when a required inventory has been confirmed. Empty photo and waypoint lists are returned as empty arrays.
 *             schema:
 *               type: string
 *               enum: [complete]
 *         description: Trail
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

    try {
        const searchParams = withTrailAssetExpandParams(url.searchParams);
        let trail: Trail = await event.locals.pb.send(`/remote/trail/${params.id}?` + searchParams, {
            method: "GET",
            fetch: event.fetch,
        })

        await completeTrailAssetExpands(event, [trail]);
        await enrichRecord(trail, url.searchParams.get("share") ?? undefined);
        trail.expand?.waypoints_via_trail?.sort((a, b) => (a.distance_from_start ?? 0) - (b.distance_from_start ?? 0))
        return json(trail, { headers: { vary: "Accept" } })
    } catch (e: any) {
        return handleError(e);
    }
}

async function getRequiredPhotoInventory(event: RequestEvent): Promise<Response> {
    const headers = { Vary: "Accept", "Cache-Control": "no-store" };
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
 *         description: Invalid trail update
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
