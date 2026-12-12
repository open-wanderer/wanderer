import { proxyTrack, TrackParamsSchema, TrackQuerySchema, trackBackendPath } from '#lib/server/track_proxy.ts';
import { handleError } from '#lib/util/api_util.ts';
import { type RequestEvent } from '@sveltejs/kit';

/**
 * @swagger
 * /api/v1/trail/{id}/track:
 *   get:
 *     summary: Get the stored track of a trail
 *     description: >
 *       Returns the gzipped GeoJSON track the server derived from the trail's
 *       GPX file. Proxies to the internal Go backend's /trail/{id}/track route,
 *       forwarding the caller's own auth token and the share token. Every
 *       response carries `Cache-Control: private, no-cache` and the ETag of the
 *       track file, so a client revalidates with If-None-Match.
 *     tags:
 *       - Trail
 *     parameters:
 *       - in: path
 *         name: id
 *         required: true
 *         schema:
 *           type: string
 *         description: Trail id (15 lowercase letters or digits)
 *       - in: query
 *         name: share
 *         required: false
 *         schema:
 *           type: string
 *           maxLength: 256
 *         description: Share token that grants access to a private trail
 *       - in: header
 *         name: If-None-Match
 *         required: false
 *         schema:
 *           type: string
 *         description: ETag of a copy the client already has
 *     responses:
 *       200:
 *         description: >
 *           The gzipped GeoJSON FeatureCollection of the trail. Its `wanderer`
 *           member carries `v` (format version) and `elevation`
 *           (`file`, `dem` or `none`).
 *         content:
 *           application/gzip:
 *             schema:
 *               type: string
 *               format: binary
 *       304:
 *         description: The track matches the ETag sent in If-None-Match
 *       400:
 *         description: Invalid trail id or share token
 *       404:
 *         description: No access or no track yet
 *       503:
 *         description: The backend cannot be reached
 *       504:
 *         description: The backend did not respond
 */
export async function GET(event: RequestEvent) {
  try {
    const { id } = TrackParamsSchema.parse(event.params);
    const { share } = TrackQuerySchema.parse(Object.fromEntries(event.url.searchParams));
    return await proxyTrack(event, trackBackendPath('trail', id, share));
  } catch (e) {
    return handleError(e);
  }
}
