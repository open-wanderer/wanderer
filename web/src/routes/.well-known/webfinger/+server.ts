import { error, type RequestEvent } from '@sveltejs/kit';
import type PocketBase from "pocketbase";
// @ts-ignore
import { ORIGIN } from "$app/env/private"
// @ts-ignore
import { handleError } from "#lib/util/api_util.ts";
// @ts-ignore
import { splitUsername } from "#lib/util/activitypub_util.ts";
// @ts-ignore
import type { WebfingerResponse } from '#lib/models/activitypub/webfinger_response.ts';

async function instanceResponse(event: RequestEvent, hostname: string) {
    const locals = event.locals as typeof event.locals & { pb: PocketBase };
    const iri = `${ORIGIN}/api/v1/activitypub/instance`;
    // Same lookup as the instance actor document, so both name the same row.
    await locals.pb.collection("activitypub_actors").getFirstListItem(`actor_type='instance'&&is_local=true`, { sort: "@rowid" });

    const r: WebfingerResponse = {
        subject: `acct:${hostname}@${hostname}`,
        aliases: [iri],
        links: [
            {
                rel: 'self',
                type: 'application/activity+json',
                href: iri,
            },
            {
                rel: 'http://webfinger.net/rel/profile-page',
                type: 'text/html',
                href: `${ORIGIN}/`,
            },
        ],
    }

    return Response.json(r)
}

export async function GET(event: RequestEvent) {

    try {
        const resource = event.url.searchParams.get("resource")

        if (!resource) {
            return error(400, "Bad request");
        }

        let iri: string;
        let profile: string;
        let handle: string;
        const hostname = new URL(ORIGIN).hostname;
        if (resource.startsWith("acct:")) {
            const [username, domain] = splitUsername(resource.replace("acct:", ""))

            if (username.toLowerCase() === hostname && domain?.toLowerCase() === hostname) {
                return await instanceResponse(event, hostname);
            }

            if (hostname !== domain) {
                return Response.json({ message: "Not found" }, { status: 404 });
            }
            iri = `${ORIGIN}/api/v1/activitypub/user/${username.toLowerCase()}`
            profile = `${ORIGIN}/profile/@${username.toLowerCase()}`
            handle = resource;

        } else if (new RegExp(`${ORIGIN}\/profile\/@.*`, "g").test(resource)) {
            const username = resource.split('/').pop()!.replace("@", "")
            iri = `${ORIGIN}/api/v1/activitypub/user/${username.toLowerCase()}`
            profile = `${ORIGIN}/profile/@${username.toLowerCase()}`
            handle = `@${username}@${hostname}`
        } else {
            return error(400, "Bad request");
        }

        const locals = event.locals as typeof event.locals & { pb: PocketBase };
        const actor = await locals.pb.collection("activitypub_actors").getFirstListItem(`iri='${iri}'`)

        const r: WebfingerResponse = {
            subject: handle,
            aliases: [handle, profile],
            links: [
                {
                    rel: 'self',
                    type: 'application/activity+json',
                    href: iri,
                },
                {
                    rel: 'http://webfinger.net/rel/profile-page',
                    type: 'text/html',
                    href: profile,
                },
            ],
        }

        return Response.json(r)
    } catch (err) {
        return handleError(err)
    }
}
