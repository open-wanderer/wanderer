import type { Trail } from "#lib/models/trail.ts";
import { withParseSlot } from "#lib/server/parse_slot.ts";
import { Collection, handleError, uploadUpdate } from "#lib/util/api_util.ts";
import { convertFormGpx } from "#lib/util/gpx_util.ts";
import { RecordIdSchema } from "#lib/models/api/base_schema.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/trail/form/{id}:
 *   post:
 *     summary: Update trail with file upload
 *     description: >
 *       Updates a trail with file upload (GPX/photos) and date normalization. The record is addressed by the `id` path parameter; an `id` in the body is optional and must match it (400 `id_mismatch` otherwise).
 *       A `gpx` part replaces the track: the file is converted to GPX (FIT, KML, KMZ and TCX are accepted) and the server then measures it.
 *       The server overwrites `distance`, `polyline`, the bounding box and `bounding_box_diagonal` from the file. It overwrites `duration` when the file carries times, and `elevation_gain` and `elevation_loss` from the file's elevation; for a file without elevation they come from Valhalla elevation data when the server has `VALHALLA_URL` set, else from the values sent in this request, else they are 0.
 *       `lat` and `lon` move to the start of the new file unless the request sends `lat` or `lon`; a start of 0, 0 counts as not sent. `name` and `date` are filled from the file only when neither the request nor the stored trail has one.
 *       `moving_duration` is never derived from the file: it is set to 0 when a `gpx` replaces the track and the request does not send it.
 *       `elevation_source` (`dem` or `file`) is a request-only field that is never stored. `dem` replaces the elevation gain, loss and track heights with terrain data measured by the server, `file` restores the heights of the GPX file (the new `gpx` part when the request has one, otherwise the stored file); a failure of that step refuses the save with the codes of `/api/v1/elevation/correct`.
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
 *         multipart/form-data:
 *           schema:
 *             $ref: '#/components/schemas/TrailUpdateInput'
 *     responses:
 *       200:
 *         description: Trail updated
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/Trail'
 *       400:
 *         description: Bad Request (invalid id, body `id` differs from the path, or the `gpx` file cannot be parsed)
 *       401:
 *         description: Unauthorized
 *       404:
 *         description: Not Found
 *       413:
 *         description: The `gpx` file is too large to parse
 *       500:
 *         description: Internal Server Error
 *       503:
 *         description: Too many files are waiting to be parsed
 */
export async function POST(event: RequestEvent) {
    if (!event.locals.user) {
        return Response.json({ message: "Unauthorized" }, { status: 401 });
    }
    try {
        RecordIdSchema.parse(event.params);
        const data = await event.request.formData();
        if (data.has("gpx")) {
            await withParseSlot(() => convertFormGpx(data, "trails"));
        }
        const r = await uploadUpdate<Trail>(event, Collection.trails, data)
        enrichRecord(r);
        return Response.json(r);
    } catch (e) {
        return handleError(e)
    }
}


function enrichRecord(r: Trail) {
    r.date = r.date?.substring(0, 10) ?? "";
    for (const log of r.expand?.summit_logs_via_trail ?? []) {
        log.date = log.date.substring(0, 10);
    }
}