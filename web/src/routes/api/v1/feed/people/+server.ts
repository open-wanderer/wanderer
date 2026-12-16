import { peopleSuggestions } from "#lib/server/people_suggestions.ts";
import { handleError } from "#lib/util/api_util.ts";
import { error, type RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/feed/people:
 *   get:
 *     summary: Suggest people to follow
 *     description: Up to three people on this instance whom the signed-in user does not follow yet and who have public trails, with the number of those trails.
 *     tags:
 *       - Feed
 *     responses:
 *       200:
 *         description: The suggestions
 *         content:
 *           application/json:
 *             schema:
 *               type: array
 *               items:
 *                 type: object
 *                 properties:
 *                   actor:
 *                     type: object
 *                   publicTrails:
 *                     type: integer
 *       401:
 *         description: Unauthorized
 *       500:
 *         description: Internal Server Error
 */
export async function GET(event: RequestEvent) {
    try {
        const actor = event.locals.user?.actor;
        if (!actor) {
            error(401, "Unauthorized");
        }
        return Response.json(await peopleSuggestions(event.locals.pb, actor));
    } catch (e) {
        return handleError(e);
    }
}
