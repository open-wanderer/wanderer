import { ORIGIN } from '$app/env/private';

import type { Actor } from '#lib/models/activitypub/actor.ts';
import type { UserAnonymous } from "#lib/models/user.ts";
import { splitUsername } from '#lib/util/activitypub_util.ts';
import { handleError } from '#lib/util/api_util.ts';
import { error, type RequestEvent } from '@sveltejs/kit';
import { type APActor, type APRoot } from 'activitypub-types';


/**
 * @swagger
 * /api/v1/activitypub/user/{handle}:
 *   get:
 *     summary: Get ActivityPub actor profile
 *     description: Retrieves an ActivityPub Person object for a user with public key
 *     tags:
 *       - ActivityPub
 *     parameters:
 *       - in: path
 *         name: handle
 *         required: true
 *         schema:
 *           type: string
 *     responses:
 *       200:
 *         description: ActivityPub Person object with publicKey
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
        let fullUsername = event.params.handle;
        if (!fullUsername) {
            return Response.json({ message: "Bad request" }, { status: 400 });
        }

        fullUsername = fullUsername.replace(/^@/, "");

        const [username, domain] = splitUsername(fullUsername, ORIGIN)

        const actor: Actor = await event.locals.pb.collection("activitypub_actors").getFirstListItem(event.locals.pb.filter("preferred_username:lower={:username} && is_local=true && actor_type!='instance'", { username: username?.toLowerCase() ?? "" }))
        const user: UserAnonymous = await event.locals.pb.collection("users_anonymous").getOne(actor.user!)


        const id = `${ORIGIN}/api/v1/activitypub/user/${username}`

        const suspended = actor.suspended === true

        const r: APRoot<APActor & { manuallyApprovesFollowers: boolean, suspended?: boolean, publicKey: { id: string, owner: string, publicKeyPem: string } }> = {
            "@context": [
                "https://www.w3.org/ns/activitystreams",
                "https://w3id.org/security/v1",
                ...(suspended ? [{ toot: "http://joinmastodon.org/ns#", suspended: "toot:suspended" }] : []),
            ] as APRoot<APActor>["@context"],
            id: id,
            type: "Person",
            inbox: id + '/inbox',
            outbox: id + '/outbox',
            ...(suspended ? {} : { summary: user.bio, name: actor.username }),
            preferredUsername: actor.preferred_username,
            followers: id + '/followers',
            following: id + '/following',
            manuallyApprovesFollowers: false,
            url: `${ORIGIN}/profile/@${username}`,
            published: new Date(user.created ?? "").toISOString(),
            ...(suspended ? { suspended: true } : {
                icon: {
                    type: "Image",
                    url: user.avatar ? `${ORIGIN}/api/v1/files/users/${user.id}/${user.avatar}` : undefined
                }
            }),
            publicKey: {
                id: id + '#main-key',
                owner: id,
                publicKeyPem: actor.public_key
            }

        }
        const headers = new Headers()
        headers.append("Content-Type", "application/activity+json")

        return Response.json(r, { headers });
    } catch (e) {
        return handleError(e)
    }


}

