import type { Activity } from '#lib/models/activitypub/activity.ts';
import type { Actor } from '#lib/models/activitypub/actor.ts';
import { Collection, handleError, show } from "#lib/util/api_util.ts";
import { suspendedAnswer } from '#lib/util/suspended_answer.ts';
import type { RequestEvent } from "@sveltejs/kit";
import type { APActivity, APRoot } from 'activitypub-types';
import { ClientResponseError } from 'pocketbase';

/**
 * @swagger
 * /api/v1/activitypub/activity/{id}:
 *   get:
 *     summary: Get ActivityPub activity
 *     description: Retrieves an ActivityPub Activity object by ID
 *     tags:
 *       - ActivityPub
 *     parameters:
 *       - in: path
 *         name: id
 *         required: true
 *         schema:
 *           type: string
 *     responses:
 *       200:
 *         description: ActivityPub Activity object
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *       404:
 *         description: Not Found
 *       500:
 *         description: Internal Server Error
 */
export async function GET(event: RequestEvent) {
    try {
        const a = await show<Activity>(event, Collection.activitypub_activities)

        // An activity whose actor is not stored is served as it is.
        const actor = await event.locals.pb.collection(Collection.activitypub_actors)
            .getFirstListItem<Actor>(event.locals.pb.filter("iri={:iri}", { iri: a.actor }))
            .catch((e) => {
                if (e instanceof ClientResponseError && e.status === 404) return undefined;
                throw e;
            });
        if (actor?.suspended === true) {
            return suspendedAnswer();
        }

        const activity: APRoot<APActivity> = {
            id: a.iri,
            type: a.type,
            actor: a.actor,
            to: a.to,
            cc: a.cc,
            published: a.published,
            object: a.object

        }

        const headers = new Headers()
        headers.append("Content-Type", "application/activity+json")

        return Response.json({
            "@context": [
                "https://www.w3.org/ns/activitystreams",
            ], ...activity
        }, { headers })
    } catch (e: any) {
        return handleError(e)
    }
}