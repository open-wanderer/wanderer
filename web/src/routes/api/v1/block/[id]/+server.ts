import { Collection, handleError, remove } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/block/{id}:
 *   delete:
 *     summary: Unblock an actor
 *     description: Deletes one of the signed-in user's blocks. Follows and shares removed by the block are not restored.
 *     tags:
 *       - Blocks
 *     parameters:
 *       - in: path
 *         name: id
 *         required: true
 *         schema:
 *           type: string
 *     responses:
 *       200:
 *         description: Block deleted
 *       400:
 *         description: Bad Request
 *       404:
 *         description: Not Found
 *       500:
 *         description: Internal Server Error
 */
export async function DELETE(event: RequestEvent) {
    try {
        const r = await remove(event, Collection.blocks)
        return Response.json(r);
    } catch (e: any) {
        return handleError(e)
    }
}
