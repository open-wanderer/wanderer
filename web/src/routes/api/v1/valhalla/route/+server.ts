import { forwardValhalla } from "#lib/server/valhalla_forward.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/valhalla/route:
 *   post:
 *     summary: Get route data
 *     description: Forwards the request to the backend, which queries the Valhalla service for routing data and answers Valhalla's route JSON unchanged.
 *     tags:
 *       - Valhalla
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             properties:
 *               locations:
 *                 type: array
 *                 items:
 *                   type: object
 *                   required: [lat, lon]
 *                   properties:
 *                     lat:
 *                       type: number
 *                     lon:
 *                       type: number
 *               costing:
 *                 type: string
 *               costing_options:
 *                 type: object
 *               directions_type:
 *                 type: string
 *     responses:
 *       200:
 *         description: Route data from Valhalla
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *       400:
 *         description: Invalid request body or routing not configured on the backend
 *       401:
 *         description: Unauthorized
 *       502:
 *         description: Valhalla request failed
 */
export async function POST(event: RequestEvent): Promise<Response> {
  return forwardValhalla(event, "route");
}
