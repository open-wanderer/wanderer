import { handleError } from "#lib/util/api_util.ts";
import { sendElevationCorrection } from "#lib/server/elevation.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { z } from "zod";

const ElevationCorrectSchema = z.object({
  collection: z.enum(["trails", "summit_logs"]),
  id: z.string().regex(/^[a-z0-9]{15}$/),
  direction: z.enum(["dem", "file"]),
});

/**
 * @swagger
 * /api/v1/elevation/correct:
 *   post:
 *     summary: Update the elevation of one saved trail or summit log.
 *     description: >
 *       direction "dem" replaces the stored elevation gain, loss and track heights with terrain
 *       heights fetched by the server. direction "file" restores the heights of the stored GPX
 *       file. The GPX file itself is never changed. This is an update of the record that sends
 *       only elevation_source, so the record's update rule applies and a direction the record
 *       already has changes nothing. Only local records can be updated. Terrain heights are
 *       fetched from Valhalla, which can take up to 30 seconds. Requires a logged-in user.
 *     tags:
 *       - Trails
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [collection, id, direction]
 *             properties:
 *               collection:
 *                 type: string
 *                 enum: [trails, summit_logs]
 *               id:
 *                 type: string
 *                 pattern: "^[a-z0-9]{15}$"
 *               direction:
 *                 type: string
 *                 enum: [dem, file]
 *     responses:
 *       200:
 *         description: The record was updated.
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 id:
 *                   type: string
 *                 elevation_gain:
 *                   type: number
 *                 elevation_loss:
 *                   type: number
 *                 elevation_dem:
 *                   type: boolean
 *                 file_has_elevation:
 *                   type: boolean
 *       400:
 *         description: Bad Request - invalid_params, invalid_json or invalid_request
 *       401:
 *         description: Unauthorized
 *       404:
 *         description: The record does not exist or the caller may not update it
 *       409:
 *         description: The GPX (gpx_changed) or another field of the record (record_changed) changed while the elevation was fetched, or another update of this record is running (correction_in_progress)
 *       422:
 *         description: >
 *           The record cannot be updated - remote_record, no_gpx, gpx_unusable, no_file_heights
 *           (the file has no heights of its own) or no_terrain_data (no usable terrain heights
 *           for this track)
 *       502:
 *         description: The terrain service answered with an error (terrain_failed)
 *       503:
 *         description: Terrain heights are not available on this server (terrain_unavailable) or the server is busy with other updates (server_busy)
 *       500:
 *         description: Internal Server Error
 */
export async function POST(event: RequestEvent) {
  if (!event.locals.user) {
    return Response.json({ message: "Unauthorized" }, { status: 401 });
  }

  try {
    const body = ElevationCorrectSchema.parse(await event.request.json());
    const result = await sendElevationCorrection(event, body);

    return Response.json(result);
  } catch (e) {
    return handleError(e);
  }
}
