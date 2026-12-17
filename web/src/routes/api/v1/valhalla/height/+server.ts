import { forwardValhalla } from "#lib/server/valhalla_forward.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/valhalla/height:
 *   post:
 *     summary: Get elevation data
 *     description: Forwards the request to the backend, which queries the Valhalla service for elevation data at coordinates and answers Valhalla's height JSON unchanged. Each Valhalla request is bounded at 15 seconds.
 *     tags:
 *       - Valhalla
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *     responses:
 *       200:
 *         description: Elevation data from Valhalla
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
  return forwardValhalla(event, "height");
}
