import { handleError } from "#lib/util/api_util.ts";
import { fetchElevationState } from "#lib/server/elevation.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { z } from "zod";

const ElevationStateSchema = z.object({
  collection: z.enum(["trails", "summit_logs"]),
  ids: z
    .array(z.string().regex(/^[a-z0-9]{15}$/))
    .min(1)
    .max(100),
});

/**
 * @swagger
 * /api/v1/elevation/state:
 *   post:
 *     summary: Read whether the elevation of saved records can be updated with terrain data.
 *     description: >
 *       For up to 100 trails or summit logs, tells whether the caller may update the record's
 *       elevation, whether the stored numbers come from terrain heights and whether the stored
 *       GPX file has its own usable heights. terrain_available is false when the server cannot
 *       fetch terrain heights. Ids the caller may not see are left out of records.
 *       Requires a logged-in user.
 *     tags:
 *       - Trails
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [collection, ids]
 *             properties:
 *               collection:
 *                 type: string
 *                 enum: [trails, summit_logs]
 *               ids:
 *                 type: array
 *                 minItems: 1
 *                 maxItems: 100
 *                 items:
 *                   type: string
 *                   pattern: "^[a-z0-9]{15}$"
 *     responses:
 *       200:
 *         description: The state of each record.
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 terrain_available:
 *                   type: boolean
 *                 records:
 *                   type: object
 *                   additionalProperties:
 *                     type: object
 *                     properties:
 *                       correctable:
 *                         type: boolean
 *                       terrain:
 *                         type: boolean
 *                       file_heights:
 *                         type: boolean
 *       400:
 *         description: Bad Request - invalid_params, invalid_json or invalid_request
 *       401:
 *         description: Unauthorized
 *       500:
 *         description: Internal Server Error
 */
export async function POST(event: RequestEvent) {
  if (!event.locals.user) {
    return Response.json({ message: "Unauthorized" }, { status: 401 });
  }

  try {
    const { collection, ids } = ElevationStateSchema.parse(
      await event.request.json(),
    );
    const state = await fetchElevationState(event, collection, ids);

    return Response.json(state);
  } catch (e) {
    return handleError(e);
  }
}
