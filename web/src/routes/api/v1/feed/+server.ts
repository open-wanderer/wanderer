import type { FeedItem } from "#lib/models/feed.ts";
import { withListPreviews } from "#lib/server/list_previews.ts";
import { Collection, handleError, list } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/feed:
 *   get:
 *     summary: Get activity feed
 *     description: Retrieves the user's activity feed
 *     tags:
 *       - Feed
 *     parameters:
 *       - in: query
 *         name: page
 *         schema:
 *           type: integer
 *       - in: query
 *         name: perPage
 *         schema:
 *           type: integer
 *       - in: query
 *         name: sort
 *         schema:
 *           type: string
 *       - in: query
 *         name: filter
 *         schema:
 *           type: string
 *       - in: query
 *         name: expand
 *         schema:
 *           type: string
 *     responses:
 *       200:
 *         description: Activity feed
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/ListResult'
 *       400:
 *         description: Bad Request
 *       500:
 *         description: Internal Server Error
 */
export async function GET(event: RequestEvent) {
    try {
        const r = await list<FeedItem>(event, Collection.feed);
        await withListPreviews(event.locals.pb, r.items);
        return Response.json(r)
    } catch (e) {
        return handleError(e)
    }

}