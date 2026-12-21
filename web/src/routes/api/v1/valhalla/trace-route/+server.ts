import { forwardValhalla } from "#lib/server/valhalla_forward.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/valhalla/trace-route:
 *   post:
 *     summary: Snap a recorded shape to the road network
 *     description: Accepts a recorded (breadcrumb) shape array and returns a decoded, road-snapped shape via Valhalla's trace_route map-matching action. No maneuvers are returned — this is track cleanup, not turn-by-turn guidance. Each Valhalla request is bounded at 15 seconds.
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
 *     responses:
 *       200:
 *         description: Decoded, road-snapped shape points
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 shape:
 *                   type: array
 *                   items:
 *                     type: object
 *                     properties:
 *                       lat:
 *                         type: number
 *                       lon:
 *                         type: number
 *       400:
 *         description: Invalid request body or routing not configured on the backend
 *       401:
 *         description: Unauthorized
 *       502:
 *         description: Valhalla request failed or answered an error (`valhalla_error`). When the trace matched only in pieces, `data.detail` is `partial_match`.
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 message:
 *                   type: string
 *                   example: valhalla_error
 *                 data:
 *                   type: object
 *                   properties:
 *                     detail:
 *                       type: string
 *                       example: partial_match
 */
export async function POST(event: RequestEvent): Promise<Response> {
  return forwardValhalla(event, "trace-route");
}
