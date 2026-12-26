import { RecordListOptionsSchema } from '#lib/models/api/base_schema.ts';
import type { StatisticActivity } from '#lib/models/statistic_activity.ts';
import type { Subcategory } from '#lib/models/subcategory.ts';
import type { SummitLog } from '#lib/models/summit_log.ts';
import type { Trail } from '#lib/models/trail.ts';
import { dropViewerBlocks, remoteProfileGate, revealedActorId } from '#lib/server/block_filter.ts';
import {
    buildCompletedTrailFilter,
    buildSummitLogStatisticsFilter,
    mergeStatisticActivities,
    ProfileStatisticsFilterSchema,
    summitLogToStatisticActivity,
    type ProfileStatisticsFilter,
} from '#lib/server/profile_statistics.ts';
import { getActorResponseForHandle } from '#lib/util/activitypub_server_util.ts';
import { Collection, handleError } from '#lib/util/api_util.ts';
import { DownloadError, fetchExternalJson } from '#lib/util/secure_fetch_util.ts';
import { error, type RequestEvent } from '@sveltejs/kit';
import { ClientResponseError } from 'pocketbase';

// Not paged: every activity of the requested range, for a long-time user too.
const MAX_REMOTE_STATS_BYTES = 32 * 1024 * 1024;

/**
 * @swagger
 * /api/v1/profile/{handle}/stats:
 *   get:
 *     summary: Get user activity statistics
 *     description: Retrieves the profile owner's summit logs and completed trails for which that owner has no summit log. An owner's summit log supersedes the completed-trail fallback regardless of the requested date range; other users' logs have no effect. Supports federation. For a remote profile the viewer blocked, the answer is empty and the other instance is not asked, unless show_blocked names that profile's actor id.
 *     tags:
 *       - Profiles
 *     parameters:
 *       - in: path
 *         name: handle
 *         required: true
 *         schema:
 *           type: string
 *       - in: query
 *         name: startDate
 *         schema:
 *           type: string
 *           format: date
 *       - in: query
 *         name: endDate
 *         schema:
 *           type: string
 *           format: date
 *       - in: query
 *         name: category
 *         schema:
 *           type: string
 *         description: Comma-separated category IDs
 *       - in: query
 *         name: subcategory
 *         schema:
 *           type: string
 *         description: Comma-separated subcategory filter values
 *       - in: query
 *         name: show_blocked
 *         schema:
 *           type: string
 *           pattern: '^[a-z0-9]{15}$'
 *         description: Actor id of a blocked author whose activities are included. Other blocks stay in force. Is never sent to another instance. For a remote profile the viewer blocked, it is the only way to receive that profile's activities.
 *     responses:
 *       200:
 *         description: Activity statistics
 *         content:
 *           application/json:
 *             schema:
 *               type: array
 *               items:
 *                 $ref: '#/components/schemas/StatisticActivity'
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
        if (!actor.id) {
            return error(404, "Actor not found");
        }

        const searchParams = Object.fromEntries(event.url.searchParams);
        const safeSearchParams = RecordListOptionsSchema.parse(searchParams);
        const statisticsFilter: ProfileStatisticsFilter =
            ProfileStatisticsFilterSchema.parse({
                startDate: event.url.searchParams.get('startDate') || undefined,
                endDate: event.url.searchParams.get('endDate') || undefined,
                category: (event.url.searchParams.get('category') ?? '')
                    .split(',')
                    .filter(Boolean),
                subcategory: (event.url.searchParams.get('subcategory') ?? '')
                    .split(',')
                    .filter(Boolean),
            });

        let activities: StatisticActivity[];
        if (actor.is_local) {
            const revealedAuthor = revealedActorId(event.url);
            const revealQuery = revealedAuthor
                ? { query: { show_blocked: revealedAuthor } }
                : {};
            const availableSubcategories = await event.locals.pb
                .collection(Collection.subcategories)
                .getFullList<Subcategory>();
            const explicitSummitLogFilter = buildSummitLogStatisticsFilter(
                statisticsFilter,
                availableSubcategories,
            );
            safeSearchParams.filter = [
                `author='${actor.id}'`,
                explicitSummitLogFilter,
            ]
                .filter(Boolean)
                .join('&&');
            const summitLogs = await event.locals.pb.collection(Collection.summit_logs)
                .getFullList<SummitLog>({ ...safeSearchParams, ...revealQuery });

            const completedTrails = await event.locals.pb
                .collection(Collection.trails)
                .getFullList<Trail>({
                    filter: buildCompletedTrailFilter(
                        actor.id,
                        statisticsFilter,
                        availableSubcategories,
                    ),
                    expand: 'category,subcategory,subcategory.category,author',
                    ...revealQuery,
                });

            activities = mergeStatisticActivities(summitLogs, completedTrails);
        } else if (remoteProfileGate(event, actor) === "closed") {
            activities = [];
        } else {
            const remoteSearchParams = new URLSearchParams(
                event.url.searchParams,
            );
            remoteSearchParams.delete('filter');
            remoteSearchParams.delete("show_blocked");
            const origin = new URL(actor.iri).origin
            const summitLogURL = `${origin}/api/v1/profile/${actor.preferred_username}/stats?` + remoteSearchParams
            const response = await fetchExternalJson(summitLogURL, { maxBytes: MAX_REMOTE_STATS_BYTES })
            if (!response.ok) {
                throw new ClientResponseError({ status: response.status, response: response.json });
            }
            const remoteActivities: Array<StatisticActivity | SummitLog> = dropViewerBlocks(response.json)
            activities = remoteActivities.map((activity) =>
                'source' in activity
                    ? activity
                    : summitLogToStatisticActivity(activity),
            );

            activities.forEach(i => {
                const collection = i.collectionId ||
                    (i.source === 'completed_trail' ? Collection.trails : Collection.summit_logs);
                i.collectionId = collection;
                i.collectionName = collection;
                i.photos = (i.photos ?? []).map(p =>
                    `${origin}/api/v1/files/${collection}/${i.id}/${p}`
                )
                if (i.gpx) {
                    i.gpx = `${origin}/api/v1/files/${collection}/${i.id}/${i.gpx}`
                }

            })
        }

        return Response.json(activities, {
            headers: {
                'Cache-Control': 'private, no-store',
                Vary: 'Cookie, Authorization',
            },
        })
    } catch (e) {
        if (e instanceof DownloadError) {
            console.warn(`federated stats for ${handle} failed`, e);
            return Response.json({ message: "remote_instance_unavailable" }, { status: 502 });
        }
        return handleError(e)
    }
}
