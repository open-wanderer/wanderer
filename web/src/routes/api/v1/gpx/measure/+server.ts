import { handleError } from "#lib/util/api_util.ts";
import { trackBodyLimit } from "#lib/server/gpx_field_limit.ts";
import { measureGpx } from "#lib/server/gpx_measure.ts";
import { readBoundedRequestBody } from "#lib/server/request_body.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { z } from "zod";

const MeasureQuerySchema = z.object({
  collection: z.enum(["trails", "summit_logs"]).default("trails"),
  filename: z.string().max(1024).optional(),
  elevation_source: z.enum(["dem"]).optional(),
});

/**
 * @swagger
 * /api/v1/gpx/measure:
 *   post:
 *     summary: Measure a GPX file without saving it.
 *     description: >
 *       Returns the numbers of this file (distance, duration, elevation gain and loss, start
 *       position, bounding box, name, date and waypoints). The values are computed by the server
 *       from the file alone. Elevation gain and loss come from the file's own elevation. A file
 *       without elevation reports 0 with elevation_source none. The save corrects such a file
 *       once with Valhalla elevation data when the server has VALHALLA_URL set. Without
 *       elevation_source this preview never contacts Valhalla.
 *       With elevation_source dem every height is replaced by terrain heights fetched by the
 *       server, even when the file has its own, which is what a save with elevation_source dem
 *       stores. That can take up to 30 seconds.
 *       Requires a logged-in user. FIT, KML, KMZ and TCX files must be converted to GPX first,
 *       for example with /api/v1/trail/convert.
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
 *         description: The collection whose save rules and size limit apply.
 *       - in: query
 *         name: filename
 *         required: false
 *         schema:
 *           type: string
 *           maxLength: 1024
 *         description: The picked file name, used as the trail name when the file has none.
 *       - in: query
 *         name: elevation_source
 *         required: false
 *         schema:
 *           type: string
 *           enum: [dem]
 *         description: Measure with terrain heights instead of the file's own.
 *     requestBody:
 *       required: true
 *       content:
 *         application/gpx+xml:
 *           schema:
 *             type: string
 *     responses:
 *       200:
 *         description: The measured values.
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *       400:
 *         description: >
 *           Bad Request - the GPX is invalid (a validation_gpx_truncated, validation_gpx_malformed,
 *           validation_gpx_too_large or validation_gpx_too_complex code on the gpx field), the
 *           collection is not supported, or the file name is too long. invalid_request for an
 *           unknown elevation_source.
 *       401:
 *         description: Unauthorized
 *       413:
 *         description: The request body is larger than a track file may be
 *       422:
 *         description: >
 *           Only with elevation_source dem - the file has no usable track (gpx_unusable) or no
 *           usable terrain heights were found for it (no_terrain_data)
 *       502:
 *         description: Only with elevation_source dem - the terrain service answered with an error (terrain_failed)
 *       503:
 *         description: >
 *           The server is busy measuring other files (server_busy), or with elevation_source dem
 *           terrain heights are not available on this server (terrain_unavailable)
 *       500:
 *         description: Internal Server Error
 */
export async function POST(event: RequestEvent) {
  if (!event.locals.user) {
    return Response.json({ message: "Unauthorized" }, { status: 401 });
  }

  try {
    const query = MeasureQuerySchema.parse(
      Object.fromEntries(event.url.searchParams),
    );
    const body = await readBoundedRequestBody(
      event.request,
      await trackBodyLimit(),
    );
    const measurement = await measureGpx(event, body, {
      collection: query.collection,
      filename: query.filename,
      elevationSource: query.elevation_source,
    });

    return Response.json(measurement);
  } catch (e) {
    return handleError(e);
  }
}
