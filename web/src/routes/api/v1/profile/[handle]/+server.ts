import type { Actor } from '#lib/models/activitypub/actor.ts';
import type { Profile } from '#lib/models/profile.ts';
import { getActorResponseForHandle } from '#lib/util/activitypub_server_util.ts';
import { handleError } from '#lib/util/api_util.ts';
import { error, type RequestEvent } from '@sveltejs/kit';

/**
 * @swagger
 * /api/v1/profile/{handle}:
 *   get:
 *     summary: Get user profile
 *     description: Retrieves a user's profile by handle, with optional federation support. The returned actor carries viewer_block, the viewer's own block, when the viewer blocked it. The key is left out for everyone else.
 *     tags:
 *       - Profiles
 *     parameters:
 *       - in: path
 *         name: handle
 *         required: true
 *         schema:
 *           type: string
 *     responses:
 *       200:
 *         description: Profile and actor data
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *       404:
 *         description: Not Found
 *       500:
 *         description: Internal Server Error
 */
// A suspended account has no name, bio, picture, join date or counts for a
// visitor, in the answer as well as on the page.
function suspendedProfile(actor: Actor, handle: string): { profile: Profile; actor: Actor } {
    return {
        profile: {
            id: actor.id!,
            username: actor.preferred_username,
            preferredUsername: actor.preferred_username,
            acct: handle,
            createdAt: "",
            bio: "",
            uri: actor.iri,
            followers: 0,
            following: 0,
            icon: "",
            suspended: true,
        },
        actor: {
            id: actor.id,
            username: actor.preferred_username,
            preferred_username: actor.preferred_username,
            domain: actor.domain,
            iri: actor.iri,
            inbox: actor.inbox,
            is_local: actor.is_local,
            actor_type: actor.actor_type,
            public_key: "",
            last_fetched: "",
            suspended: true,
        },
    };
}

export async function GET(event: RequestEvent) {
    const handle = event.params.handle;
    if (!handle) {
        return error(400, "Bad request")
    }

    try {
        const { actor, error: actorError } = await getActorResponseForHandle(event, handle, { follows: true });

        if (actor.suspended === true) {
            return Response.json(suspendedProfile(actor, handle))
        }

        const profile: Profile = {
            id: actor.id!,
            username: actor.username,
            preferredUsername: actor.preferred_username,
            acct: handle,
            createdAt: actor.published ?? "",
            bio: actor.summary ?? "",
            uri: actor.iri,
            followers: actor.follower_count ?? 0,
            following: actor.following_count ?? 0,
            icon: actor.icon ?? "",
            error: actorError ?? undefined
        }

        return Response.json({ profile, actor: actor })
    } catch (e) {
        if (e instanceof Error && e.message == "fetch failed") {
            return error(404, "Not found")
        }
        return handleError(e)
    }
}
