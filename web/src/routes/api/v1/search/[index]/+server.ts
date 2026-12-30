import { withTrailPreferenceMeiliFilter } from "#lib/server/category_preference_filter.ts";
import { error, type RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/search/{index}:
 *   post:
 *     summary: Search Meilisearch index
 *     description: >
 *       Performs a search on a specific Meilisearch index. On the trails index, difficulty is 0 (easy), 1 (moderate), 2 (difficult), or null (not specified).
 *       Use `difficulty IS NULL` for unrated trails. Sorting on difficulty places unrated trails after rated trails within the same relevance rank in either direction.
 *     tags:
 *       - Search
 *     parameters:
 *       - in: path
 *         name: index
 *         required: true
 *         schema:
 *           type: string
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required:
 *               - q
 *             properties:
 *               q:
 *                 type: string
 *               options:
 *                 type: object
 *     responses:
 *       200:
 *         description: Meilisearch search results
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *       400:
 *         description: Bad Request
 *       500:
 *         description: Internal Server Error
 */
export async function POST(event: RequestEvent) {
    const data = await event.request.json()

    try {
        if (event.params.index === "trails") {
            data.options = {
                ...(data.options ?? {}),
                filter: await withTrailPreferenceMeiliFilter(
                    event,
                    data.options?.filter,
                ),
            };
        }
        const r = await event.locals.ms.index(event.params.index as string).search(data.q, data.options);
        return Response.json(r);
    } catch (e: any) {
        console.error(e);

        throw error(e.httpStatus || 500, e)
    }
}
