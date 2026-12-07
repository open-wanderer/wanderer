import { handleError } from "#lib/util/api_util.ts";
import { sendElevationPreviewGpx } from "#lib/server/elevation.ts";
import { trackBodyLimit } from "#lib/server/gpx_field_limit.ts";
import { readBoundedRequestBody } from "#lib/server/request_body.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { z } from "zod";

const PreviewQuerySchema = z.object({
  collection: z.enum(["trails", "summit_logs"]).default("trails"),
});

/**
 * @swagger
 * /api/v1/elevation/preview/gpx:
 *   post:
 *     summary: Preview the terrain elevation of a GPX file without saving it.
 *     description: >
 *       Returns the elevation gain and loss that terrain heights fetched by the server give for
 *       the track of this file. Nothing is stored and the bytes are forwarded unchanged. The
 *       answer also says whether the file has heights of its own (file_heights). Terrain heights
 *       are fetched from Valhalla, which can take up to 30 seconds. Requires a logged-in user.
 *       FIT, KML, KMZ and TCX files must be converted to GPX first, for example with
 *       /api/v1/trail/convert.
 *     tags:
 *       - Trails
 *     parameters:
 *       - in: query
 *         name: collection
 *         required: false
 *         schema:
 *           type: string
 *           enum: [trails, summit_logs]
 *           default: trails
 *         description: The collection whose size limit applies.
 *     requestBody:
 *       required: true
 *       content:
 *         application/gpx+xml:
 *           schema:
 *             type: string
 *     responses:
 *       200:
 *         description: The terrain numbers of this file.
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 elevation_gain:
 *                   type: number
 *                 elevation_loss:
 *                   type: number
 *                 terrain:
 *                   type: boolean
 *                   description: The numbers come from terrain heights.
 *                 file_heights:
 *                   type: boolean
 *                   description: The file has its own usable heights.
 *       400:
 *         description: >
 *           Bad Request - the GPX is invalid (a validation_gpx_truncated, validation_gpx_malformed,
 *           validation_gpx_too_large or validation_gpx_too_complex code on the gpx field) or the
 *           collection is not supported (invalid_request).
 *       401:
 *         description: Unauthorized
 *       413:
 *         description: The request body is larger than a track file may be
 *       422:
 *         description: The file has no usable track (gpx_unusable) or no usable terrain heights were found for it (no_terrain_data)
 *       502:
 *         description: The terrain service answered with an error (terrain_failed)
 *       503:
 *         description: Terrain heights are not available on this server (terrain_unavailable) or the server is busy with other requests (server_busy)
 *       500:
 *         description: Internal Server Error
 */
export async function POST(event: RequestEvent) {
  if (!event.locals.user) {
    return Response.json({ message: "Unauthorized" }, { status: 401 });
  }

  try {
    const query = PreviewQuerySchema.parse(
      Object.fromEntries(event.url.searchParams),
    );
    const body = await readBoundedRequestBody(
      event.request,
      await trackBodyLimit(),
    );
    const result = await sendElevationPreviewGpx(event, body, query.collection);

    return Response.json(result);
  } catch (e) {
    return handleError(e);
  }
}
