import { handleError } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/plugin-system/trail-send:
 *   post:
 *     summary: Send trail through plugin
 *     description: Sends an existing trail to an enabled plugin provider. v2 transfers optionally include current waypoints and return a structured outcome. Partial and unknown outcomes never trigger an automatic retry.
 *     tags:
 *       - Plugins
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required:
 *               - pluginId
 *               - trailId
 *             properties:
 *               pluginId:
 *                 type: string
 *               trailId:
 *                 type: string
 *               share:
 *                 type: string
 *                 description: Optional share token used to authorize sending a shared trail.
 *               protocol:
 *                 type: string
 *                 enum: [v1, v2]
 *                 description: Defaults to legacy v1. The plugin listing declares the supported protocol.
 *               includeWaypoints:
 *                 type: boolean
 *                 default: false
 *                 description: Available only with v2 and declared waypoint support.
 *     responses:
 *       200:
 *         description: Transfer outcome. For v2, inspect result.status; HTTP 200 alone does not confirm success.
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 ok:
 *                   type: boolean
 *                 result:
 *                   type: object
 *                   description: Present for v2. No persistent receipt or automatic continuation is provided.
 *                   required: [status, route, waypointResults, waypointCounts]
 *                   properties:
 *                     status:
 *                       type: string
 *                       enum: [complete, partial, failed, unknown]
 *                     remoteResource:
 *                       type: object
 *                       properties:
 *                         id:
 *                           type: string
 *                         url:
 *                           type: string
 *                           format: uri
 *                           description: Optional HTTP(S) link to the target route.
 *                     route:
 *                       type: object
 *                       required: [status]
 *                       properties:
 *                         status:
 *                           type: string
 *                           enum: [transferred, not_transferred, unknown]
 *                         reason:
 *                           type: string
 *                           description: Normalized reason code.
 *                     waypointResults:
 *                       type: array
 *                       nullable: true
 *                       items:
 *                         type: object
 *                         required: [id, status]
 *                         properties:
 *                           id:
 *                             type: string
 *                             description: Local waypoint ID.
 *                           status:
 *                             type: string
 *                             enum: [transferred, not_transferred, unknown]
 *                           reason:
 *                             type: string
 *                             description: Normalized reason code.
 *                     waypointCounts:
 *                       type: object
 *                       required: [requested, transferred, skipped, unknown]
 *                       properties:
 *                         requested:
 *                           type: integer
 *                           minimum: 0
 *                         transferred:
 *                           type: integer
 *                           minimum: 0
 *                         skipped:
 *                           type: integer
 *                           minimum: 0
 *                         unknown:
 *                           type: integer
 *                           minimum: 0
 *                     warnings:
 *                       type: array
 *                       items:
 *                         type: string
 *                       description: Normalized warning codes; contains no provider response bodies.
 *       400:
 *         description: Bad request. Known preflight conditions may include a stable code in data.operation.code. An uncoded v1 error does not confirm that there was no upload.
 *       401:
 *         description: Unauthorized
 *       403:
 *         description: Forbidden
 *       404:
 *         description: Not Found
 *       409:
 *         description: Plugin connection is busy. The error code is data.operation.code (plugin_instance_busy).
 *       500:
 *         description: Internal Server Error
 */
export async function POST(event: RequestEvent) {
    try {
        const body = await event.request.json();
        const r = await event.locals.pb.send("/plugins/trail-send", {
            method: "POST",
            body,
            fetch: event.fetch,
            requestKey: null,
            redirect: "error",
        });
        return Response.json(r);
    } catch (e: any) {
        return handleError(e);
    }
}
