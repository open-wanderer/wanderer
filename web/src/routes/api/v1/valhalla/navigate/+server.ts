import { forwardValhalla } from "#lib/server/valhalla_forward.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/valhalla/navigate:
 *   post:
 *     summary: Get turn-by-turn navigation maneuvers
 *     description: Accepts a trail waypoint array and returns a structured maneuver list with decoded shape points for Flutter navigation. Each Valhalla request is bounded at 15 seconds.
 *     tags:
 *       - Valhalla
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required:
 *               - shape
 *             properties:
 *               shape:
 *                 type: array
 *                 minItems: 2
 *                 maxItems: 500
 *                 items:
 *                   type: object
 *                   required: [lat, lon]
 *                   properties:
 *                     lat:
 *                       type: number
 *                       minimum: -90
 *                       maximum: 90
 *                     lon:
 *                       type: number
 *                       minimum: -180
 *                       maximum: 180
 *               costing:
 *                 type: string
 *                 enum: [pedestrian, bicycle]
 *                 default: pedestrian
 *               language:
 *                 type: string
 *                 example: de-DE
 *                 description: Language tag of the instructions, one that Valhalla supports. Without it, or with a value that is not a supported tag, the instructions are in English.
 *     responses:
 *       200:
 *         description: Maneuver list and decoded shape points
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 maneuvers:
 *                   type: array
 *                   items:
 *                     type: object
 *                     properties:
 *                       instruction:
 *                         type: string
 *                       length:
 *                         type: number
 *                       begin_shape_index:
 *                         type: integer
 *                       bearing:
 *                         type: number
 *                 shape:
 *                   type: array
 *                   items:
 *                     type: array
 *                     items:
 *                       type: number
 *                 language:
 *                   type: string
 *                   example: de-DE
 *                   description: Language tag the instructions are really in, which differs from the requested one when Valhalla does not support it. Missing when Valhalla does not report it.
 *       400:
 *         description: Invalid request body or routing not configured on the backend
 *       401:
 *         description: Unauthorized
 *       502:
 *         description: Valhalla request failed or answered an error
 */
export async function POST(event: RequestEvent): Promise<Response> {
  return forwardValhalla(event, "navigate");
}
