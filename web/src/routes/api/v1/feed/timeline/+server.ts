import { timelinePage } from "#lib/server/feed_timeline.ts";
import { handleError } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { z } from "zod";

const TimelineQuerySchema = z.object({
    scope: z.enum(["local", "connected"]),
    perPage: z.coerce.number().int().min(1).max(50).default(10),
    before: z.string().regex(/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(\.\d+)?Z$/).optional(),
});

/**
 * @swagger
 * /api/v1/feed/timeline:
 *   get:
 *     summary: Get a public timeline
 *     description: Public trails, lists and summit logs, newest first, by authors on this instance (scope local) or on the instances it is connected to (scope connected). Items have the shape of feed items.
 *     tags:
 *       - Feed
 *     parameters:
 *       - in: query
 *         name: scope
 *         required: true
 *         schema:
 *           type: string
 *           enum: [local, connected]
 *       - in: query
 *         name: perPage
 *         schema:
 *           type: integer
 *           minimum: 1
 *           maximum: 50
 *       - in: query
 *         name: before
 *         description: The next value of the previous page; returns items created before it.
 *         schema:
 *           type: string
 *     responses:
 *       200:
 *         description: One page of the timeline
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 items:
 *                   type: array
 *                   items:
 *                     type: object
 *                 next:
 *                   type: string
 *                   nullable: true
 *       400:
 *         description: Bad Request
 *       500:
 *         description: Internal Server Error
 */
export async function GET(event: RequestEvent) {
    try {
        const query = TimelineQuerySchema.parse(Object.fromEntries(event.url.searchParams));
        return Response.json(await timelinePage(event.locals.pb, query.scope, query.perPage, query.before));
    } catch (e) {
        return handleError(e);
    }
}
