import { RecordIdSchema, RecordIdValueSchema } from "#lib/models/api/base_schema.ts";
import { handleError } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { z } from "zod";

const TrailThumbnailSchema = z.object({
    asset: RecordIdValueSchema.nullable().optional(),
});

/**
 * @swagger
 * /api/v1/trail/{id}/thumbnail:
 *   patch:
 *     summary: Set trail thumbnail
 *     description: >
 *       Atomically selects the linked photo `asset` as thumbnail (`trail_assets.is_thumbnail`), replacing any existing
 *       mark. Without `asset`, or with `null`, the mark is cleared. Trail responses report the marked
 *       photo's index in `photos` as `thumbnail`, or else the first photo's. A generated route preview counts only
 *       when the trail has no other photo, even when it is marked.
 *       Requires the trail's author or an edit share.
 *     tags:
 *       - Trails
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
 *             type: object
 *             properties:
 *               asset:
 *                 type: string
 *                 nullable: true
 *                 description: ID of a photo asset linked to the trail
 *     responses:
 *       200:
 *         description: Thumbnail updated
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 acknowledged:
 *                   type: boolean
 *       400:
 *         description: Invalid id or body, or the asset is not linked to the trail
 *       401:
 *         description: Unauthorized
 *       403:
 *         description: Insufficient permissions for trail
 *       404:
 *         description: Trail not found
 *       500:
 *         description: Internal Server Error
 */
export async function PATCH(event: RequestEvent) {
    try {
        if (!event.locals.user?.actor) {
            return Response.json({ message: "Unauthorized" }, { status: 401 });
        }

        const { id } = RecordIdSchema.parse(event.params);
        const data = TrailThumbnailSchema.parse(await event.request.json());
        const result = await event.locals.pb.send<{ acknowledged: boolean }>(`/trail/${id}/thumbnail`, {
            method: "PATCH",
            body: data,
            fetch: event.fetch,
            requestKey: null,
        });
        return Response.json(result);
    } catch (e) {
        return handleError(e);
    }
}
