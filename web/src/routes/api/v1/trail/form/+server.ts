import type { Trail } from '#lib/models/trail.ts';
import { Collection, handleError, uploadCreate } from '#lib/util/api_util.ts';
import type { RequestEvent } from '@sveltejs/kit';

/**
 * @swagger
 * /api/v1/trail/form:
 *   put:
 *     summary: Create trail with file upload
 *     description: >
 *       Creates a new trail with file upload (GPX/photos) and date normalization.
 *       The server measures the `gpx` file (distance, duration, elevation, polyline and bounding box, as described for `POST /api/v1/trail/form/{id}`); `name`, `date`, `lat` and `lon` come from the file when the request does not send them (a start of 0, 0 counts as not sent).
 *       `elevation_source` (`dem` or `file`) is a request-only field that is never stored. `dem` replaces the elevation gain, loss and track heights with terrain data measured by the server, `file` restores the heights of the GPX file (the new `gpx` part when the request has one); a failure of that step refuses the save with the codes of `/api/v1/elevation/correct`.
 *     tags:
 *       - Trails
 *     requestBody:
 *       required: true
 *       content:
 *         multipart/form-data:
 *           schema:
 *             $ref: '#/components/schemas/TrailCreateInput'
 *     responses:
 *       201:
 *         description: Trail created
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/Trail'
 *       400:
 *         description: Bad Request
 *       500:
 *         description: Internal Server Error
 */
export async function PUT(event: RequestEvent) {
    try {        
        const r = await uploadCreate<Trail>(event, Collection.trails)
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