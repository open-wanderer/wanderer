import type { SummitLog } from "#lib/models/summit_log.ts";
import { withParseSlot } from "#lib/server/parse_slot.ts";
import { Collection, handleError, uploadUpdate } from "#lib/util/api_util.ts";
import { convertFormGpx } from "#lib/util/gpx_util.ts";
import { RecordIdSchema } from "#lib/models/api/base_schema.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/summit-log/form/{id}:
 *   post:
 *     summary: Update summit log with file upload
 *     description: >
 *       Updates a summit log with file upload (photos/GPX) and date normalization. The record is addressed by the `id` path parameter; an `id` in the body is optional and must match it (400 `id_mismatch` otherwise).
 *       A `gpx` part replaces the track: the file is converted to GPX (FIT, KML, KMZ and TCX are accepted) and the server then measures it.
 *       The server overwrites `distance` from the file, `duration` when the file carries times, and `elevation_gain` and `elevation_loss` from the file's elevation; for a file without elevation they come from Valhalla elevation data when the server has `VALHALLA_URL` set, else from the values sent in this request, else they are 0.
 *     tags:
 *       - Summit Logs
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
 *             $ref: '#/components/schemas/SummitLogUpdateInput'
 *     responses:
 *       200:
 *         description: Summit log updated
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/SummitLog'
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
            await withParseSlot(() => convertFormGpx(data, "summit_logs"));
        }
        const r = await uploadUpdate<SummitLog>(event, Collection.summit_logs, data)
        r.date = r.date?.substring(0, 10) ?? "";
        return Response.json(r);
    } catch (e) {
        return handleError(e)
    }
}
