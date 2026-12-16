import { ORIGIN } from '$app/env/private';

import type { Actor } from '#lib/models/activitypub/actor.ts';
import type { Follow } from '#lib/models/follow.ts';
import { splitUsername } from '#lib/util/activitypub_util.ts';
import { handleError } from '#lib/util/api_util.ts';
import { suspendedAnswer } from '#lib/util/suspended_answer.ts';
import { error, type RequestEvent } from '@sveltejs/kit';
import type { APOrderedCollectionPage, APRoot } from 'activitypub-types';
import type { ListResult } from 'pocketbase';


/**
 * @swagger
 * /api/v1/activitypub/user/{handle}/followers:
 *   get:
 *     summary: Get ActivityPub followers collection
 *     description: Retrieves an OrderedCollection paginated list of followers for a user
 *     tags:
 *       - ActivityPub
 *     parameters:
 *       - in: path
 *         name: handle
 *         required: true
 *         schema:
 *           type: string
 *       - in: query
 *         name: page
 *         schema:
 *           type: integer
 *     responses:
 *       200:
 *         description: ActivityPub OrderedCollectionPage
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
        const page = event.url.searchParams.get("page") ?? "1"

        const intPage = parseInt(page);

        let fullUsername = event.params.handle;
        if (!fullUsername) {
            return Response.json({ message: "Bad request" }, { status: 400 });
        }

        fullUsername = fullUsername.replace(/^@/, "");

        const [username, domain] = splitUsername(fullUsername, ORIGIN)

        const actor: Actor = await event.locals.pb.collection("activitypub_actors").getFirstListItem(event.locals.pb.filter("preferred_username:lower={:username} && is_local=true && actor_type!='instance'", { username: username?.toLowerCase() ?? "" }))

        if (actor.suspended === true) {
            return suspendedAnswer();
        }

        const followers: ListResult<Follow> = await event.locals.pb.collection("follows").getList(intPage, 10, { sort: "-created", filter: `followee='${actor.id}'&&status='accepted'`, expand: "follower" })

        const id = actor.iri;

        const hasNextPage = intPage * 10 < followers.totalItems;

        const followersPage: APRoot<APOrderedCollectionPage> = {
            "@context": [
                "https://www.w3.org/ns/activitystreams",
            ],
            type: "OrderedCollectionPage",
            first: id + "/followers?page=1",
            ...(intPage > 1 ? { prev: `${id}/followers?page=${intPage - 1}` } : {}),
            ...(hasNextPage ? { next: `${id}/followers?page=${intPage + 1}` } : {}),
            partOf: id + "/followers",
            totalItems: followers.totalItems,
        orderedItems: followers.items.filter(f => f.expand?.follower !== undefined).map<string>(f => f.expand!.follower.iri)
        }

        const headers = new Headers()
        headers.append("Content-Type", "application/activity+json")

        // Without ?page, serve the collection itself (required by GoToSocial).
        if (!event.url.searchParams.has("page")) {
            return Response.json({
                "@context": "https://www.w3.org/ns/activitystreams",
                id: `${id}/followers`,
                type: "OrderedCollection",
                totalItems: followers.totalItems,
                first: `${id}/followers?page=1`,
            }, { headers });
        }

        return Response.json(followersPage, { headers });
    } catch (e) {
        return handleError(e)
    }


}

