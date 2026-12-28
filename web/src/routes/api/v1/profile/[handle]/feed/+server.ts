import { withListPreviews } from "#lib/server/list_previews.ts";
import { RecordListOptionsSchema } from '#lib/models/api/base_schema.ts';
import { type FeedItem } from '#lib/models/feed.ts';
import type { List } from '#lib/models/list.ts';
import type { SummitLog } from '#lib/models/summit_log.ts';
import type { Trail } from '#lib/models/trail.ts';
import { getActorResponseForHandle } from '#lib/util/activitypub_server_util.ts';
import { Collection, handleError } from '#lib/util/api_util.ts';
import { DownloadError, fetchExternalJson } from '#lib/util/secure_fetch_util.ts';
import { error, type RequestEvent } from '@sveltejs/kit';
import { ClientResponseError, type ListResult } from 'pocketbase';

// A page of feed items, with their expanded trails and lists.
const MAX_REMOTE_FEED_BYTES = 8 * 1024 * 1024;

/**
 * A trail in a remote feed may belong to a third instance, or to this one. Links
 * combine its author's handle with its id there, not with the id of the remote's copy.
 */
function useOriginalId(trail: Trail | undefined) {
    const id = trail?.iri?.match(/\/api\/v1\/trail\/([^/?#]+)$/)?.[1]
    if (trail && id) {
        trail.id = id
    }
}

/**
 * @swagger
 * /api/v1/profile/{handle}/feed:
 *   get:
 *     summary: Get user activity feed
 *     description: Retrieves activity feed for a user, with federation support
 *     tags:
 *       - Profiles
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
 *       - in: query
 *         name: perPage
 *         schema:
 *           type: integer
 *     responses:
 *       200:
 *         description: FeedItem list
 *         content:
 *           application/json:
 *             schema:
 *               $ref: '#/components/schemas/ListResult'
 *       404:
 *         description: Not Found
 *       500:
 *         description: Internal Server Error
 *       502:
 *         description: The instance of a federated profile could not be reached safely
 */
export async function GET(event: RequestEvent) {
    const handle = event.params.handle;
    if (!handle) {
        return error(400, "Bad request")
    }

    try {
        const { actor } = await getActorResponseForHandle(event, handle);

        const searchParams = Object.fromEntries(event.url.searchParams);
        const safeSearchParams = RecordListOptionsSchema.parse(searchParams);

        let feed: ListResult<FeedItem>;
        if (actor.is_local) {
            feed = await event.locals.pb.collection(Collection.profile_feed)
                .getList<FeedItem>(safeSearchParams.page, safeSearchParams.perPage, {
                    ...safeSearchParams,
                    // The view has no order of its own; id breaks ties between entries created at the same time.
                    sort: safeSearchParams.sort || "-created,id",
                    filter: `actor='${actor.id}'`,
                })
            await withListPreviews(event.locals.pb, feed.items)
        } else {
            const origin = new URL(actor.iri).origin
            const feedURL = `${origin}/api/v1/profile/${actor.preferred_username}/feed?` + event.url.searchParams

            const response = await fetchExternalJson(feedURL, { maxBytes: MAX_REMOTE_FEED_BYTES })
            if (!response.ok) {
                throw new ClientResponseError({ status: response.status, response: response.json });
            }
            feed = response.json

            feed.items.forEach(f => {
                if (f.type == "trail") {
                    const trail = f.expand.item as Trail
                    trail.photos = trail.photos.map(p =>
                        `${origin}/api/v1/files/trails/${f.item}/${p}`
                    )
                } else if (f.type == "summit_log") {
                    useOriginalId((f.expand?.item as SummitLog | undefined)?.expand?.trail)
                } else if (f.type == "list") {
                    const list = f.expand.item as List
                    if (list.avatar) {
                        list.avatar = `${origin}/api/v1/files/lists/${f.item}/${list.avatar}`
                    }
                    list.preview_trails?.forEach(trail => {
                        trail.photos = trail.photos?.map(p => `${origin}/api/v1/files/trails/${trail.id}/${p}`) ?? []
                        // After the photos, which are read from the remote's copy.
                        useOriginalId(trail)
                    })
                }
            })
        }


        return Response.json(feed)
    } catch (e) {
        if (e instanceof DownloadError) {
            console.warn(`federated feed for ${handle} failed`, e);
            return Response.json({ message: "remote_instance_unavailable" }, { status: 502 });
        }
        console.error(e)
        return handleError(e)
    }
}
