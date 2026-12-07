import { handleError } from "#lib/util/api_util.ts";
import { sendElevationPreview } from "#lib/server/elevation.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { z } from "zod";

const ElevationPreviewSchema = z.object({
  collection: z.enum(["trails", "summit_logs"]),
  id: z.string().regex(/^[a-z0-9]{15}$/),
  direction: z.enum(["dem", "file"]),
});

/**
 * @swagger
 * /api/v1/elevation/preview:
 *   post:
 *     summary: Preview the elevation of one saved trail or summit log.
 *     description: >
 *       Returns the elevation gain and loss that a correction in this direction would store for
 *       the record. The record is not changed. direction "dem" measures terrain heights fetched
 *       by the server, direction "file" answers the numbers of the stored GPX file. Only the
 *       owner of a local record may call this. Terrain heights are fetched from Valhalla, which
 *       can take up to 30 seconds. Requires a logged-in user.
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
 *         description: The numbers a correction would store.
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
 *                 terrain:
 *                   type: boolean
 *                   description: The numbers come from terrain heights.
 *                 file_heights:
 *                   type: boolean
 *                   description: The stored GPX file has its own usable heights.
 *       400:
 *         description: Bad Request - invalid_params, invalid_json or invalid_request
 *       401:
 *         description: Unauthorized
 *       404:
 *         description: The record does not exist or the caller may not update it
 *       422:
 *         description: >
 *           The record cannot be previewed - remote_record, no_gpx, gpx_unusable, no_file_heights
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
    const body = ElevationPreviewSchema.parse(await event.request.json());
    const result = await sendElevationPreview(event, body);

    return Response.json(result);
  } catch (e) {
    return handleError(e);
  }
}
