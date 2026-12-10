import type { Actor } from '#lib/models/activitypub/actor.ts';
import { BlockCreateSchema } from '#lib/models/api/block_schema.ts';
import type { Block } from '#lib/models/block.ts';
import { Collection, handleError, list } from '#lib/util/api_util.ts';
import type { RequestEvent } from '@sveltejs/kit';

/**
 * @swagger
 * /api/v1/block:
 *   get:
 *     summary: List blocks
 *     description: Retrieves a paginated list of the users the signed-in user blocks
 *     tags:
 *       - Blocks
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
 *         description: ListResult<Block>
 *       400:
 *         description: Bad Request
 *       500:
 *         description: Internal Server Error
 */
export async function GET(event: RequestEvent) {
    try {
        const r = await list<Block>(event, Collection.blocks);
        return Response.json(r)
    } catch (e: any) {
        return handleError(e);
    }
}

/**
 * @swagger
 * /api/v1/block:
 *   put:
 *     summary: Block an actor
 *     description: Blocks an actor on behalf of the signed-in user. Blocking an actor that is already blocked returns the existing block.
 *     tags:
 *       - Blocks
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             $ref: '#/components/schemas/BlockInput'
 *     responses:
 *       200:
 *         description: Block created or already present
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/Block'
 *       400:
 *         description: Bad Request. A refused block carries a code in data.blocked.code, one of block_self, block_instance_actor or block_limit.
 *       401:
 *         description: Not signed in
 *       404:
 *         description: The signed-in user has no actor
 *       500:
 *         description: Internal Server Error
 */
export async function PUT(event: RequestEvent) {
    try {
        if (!event.locals.user) {
            return Response.json({ message: "Unauthorized" }, { status: 401 });
        }

        const data = await event.request.json();
        const safeData = BlockCreateSchema.parse(data);
        const pb = event.locals.pb;

        const blocker: Actor = await pb.collection(Collection.activitypub_actors).getFirstListItem(
            pb.filter("user = {:user}", { user: event.locals.user.id }),
            { requestKey: null },
        );

        const existing = await pb.collection(Collection.blocks).getList<Block>(1, 1, {
            filter: pb.filter("blocker = {:blocker} && blocked = {:blocked}", {
                blocker: blocker.id,
                blocked: safeData.blocked,
            }),
            skipTotal: true,
            requestKey: null,
        });
        if (existing.items.length) {
            return Response.json(existing.items[0]);
        }

        const r = await pb.collection(Collection.blocks).create<Block>(
            { blocker: blocker.id, blocked: safeData.blocked },
            { requestKey: null },
        );

        return Response.json(r);
    } catch (e) {
        return handleError(e)
    }
}
