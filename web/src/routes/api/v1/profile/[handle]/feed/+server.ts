import { RecordListOptionsSchema } from '#lib/models/api/base_schema.ts';
import { dropViewerBlocks, remoteProfileGate, revealedActorId } from '#lib/server/block_filter.ts';
import { type FeedItem } from '#lib/models/feed.ts';
import type { Trail } from '#lib/models/trail.ts';
import { getActorResponseForHandle } from '#lib/util/activitypub_server_util.ts';
import { Collection, handleError } from '#lib/util/api_util.ts';
import { DownloadError, fetchExternalJson } from '#lib/util/secure_fetch_util.ts';
import { error, type RequestEvent } from '@sveltejs/kit';
import { ClientResponseError, type ListResult } from 'pocketbase';

// A page of feed items, with their expanded trails and lists.
const MAX_REMOTE_FEED_BYTES = 8 * 1024 * 1024;

/**
 * @swagger
 * /api/v1/profile/{handle}/feed:
 *   get:
 *     summary: Get user activity feed
 *     description: Retrieves activity feed for a user, with federation support. For a remote profile the viewer blocked, the answer is empty and the other instance is not asked, unless show_blocked names that profile's actor id.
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
 *       - in: query
 *         name: show_blocked
 *         schema:
 *           type: string
 *           pattern: '^[a-z0-9]{15}$'
 *         description: Actor id of a blocked author whose items are included. Other blocks stay in force. Is never sent to another instance. For a remote profile the viewer blocked, it is the only way to receive that profile's items.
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
            // RecordListOptionsSchema drops unknown keys, so the reveal travels as an SDK query option.
            const revealBlocked = revealedActorId(event.url);
            feed = await event.locals.pb.collection(Collection.profile_feed)
                .getList<FeedItem>(safeSearchParams.page, safeSearchParams.perPage, {
                    ...safeSearchParams,
                    // The view has no order of its own; id breaks ties between entries created at the same time.
                    sort: safeSearchParams.sort || "-created,id",
                    filter: `actor='${actor.id}'`,
                    ...(revealBlocked ? { query: { show_blocked: revealBlocked } } : {}),
                })
        } else {
            const gate = remoteProfileGate(event, actor);
            if (gate === "closed") {
                const emptyPage: ListResult<FeedItem> = {
                    page: safeSearchParams.page ?? 1,
                    perPage: safeSearchParams.perPage ?? 30,
                    totalItems: 0,
                    totalPages: 0,
                    items: [],
                };
                return Response.json(emptyPage);
            }
            const origin = new URL(actor.iri).origin
            const remoteSearchParams = new URLSearchParams(event.url.searchParams);
            remoteSearchParams.delete("show_blocked");
            const feedURL = `${origin}/api/v1/profile/${actor.preferred_username}/feed?` + remoteSearchParams

            const response = await fetchExternalJson(feedURL, { maxBytes: MAX_REMOTE_FEED_BYTES })
            if (!response.ok) {
                throw new ClientResponseError({ status: response.status, response: response.json });
            }
            feed = dropViewerBlocks(response.json)

            feed.items.forEach(f => {
                if (gate === "revealed" && f.expand?.item) {
                    f.expand.item.viewer_block = actor.viewer_block;
                }
                if (f.type == "trail") {
                    const trail = f.expand.item as Trail
                    trail.photos = trail.photos.map(p =>
                        `${origin}/api/v1/files/trails/${f.item}/${p}`
                    )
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
