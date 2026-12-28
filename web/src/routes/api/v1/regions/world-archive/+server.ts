import { proxyRegionArchive } from '#lib/server/region_archive.ts';
import { handleError } from '#lib/util/api_util.ts';
import { type RequestEvent } from '@sveltejs/kit';

/**
 * @swagger
 * /api/v1/regions/world-archive:
 *   get:
 *     summary: Download the instance's world map archive
 *     description: >
 *       Streams one vector map of the world as a .pmtiles file, zoom 0 to 6,
 *       about 45 MB. The instance builds it once. A 404 means there is no
 *       finished archive at the moment, so ask again later. Proxies to the
 *       internal Go backend's /regions/world-archive route, forwarding the
 *       caller's own auth token.
 *     tags:
 *       - Regions
 *     parameters:
 *       - in: header
 *         name: Range
 *         required: false
 *         schema:
 *           type: string
 *         description: Byte range to resume a download, e.g. `bytes=1048576-`
 *       - in: header
 *         name: If-Range
 *         required: false
 *         schema:
 *           type: string
 *         description: >
 *           ETag from the interrupted download. If the file changed in the
 *           meantime, the whole new file is returned with 200 instead of a 206.
 *       - in: header
 *         name: If-None-Match
 *         required: false
 *         schema:
 *           type: string
 *         description: ETag of a copy the client already has
 *     responses:
 *       200:
 *         description: The whole world .pmtiles file as a binary stream, with ETag and Last-Modified
 *         content:
 *           application/octet-stream:
 *             schema:
 *               type: string
 *               format: binary
 *       206:
 *         description: The requested byte range, with Content-Range
 *         content:
 *           application/octet-stream:
 *             schema:
 *               type: string
 *               format: binary
 *       304:
 *         description: The archive matches the ETag sent in If-None-Match
 *       401:
 *         description: Unauthorized
 *       404:
 *         description: World archive not ready yet
 *       416:
 *         description: The requested range is outside the archive
 *       500:
 *         description: Internal Server Error
 *       503:
 *         description: The backend cannot be reached or did not answer the auth checks in time
 *       504:
 *         description: The backend did not respond
 *   head:
 *     summary: Check the world map archive without downloading it
 *     tags:
 *       - Regions
 *     responses:
 *       200:
 *         description: The archive exists; Content-Length, ETag and Last-Modified describe it
 *       401:
 *         description: Unauthorized
 *       404:
 *         description: World archive not ready yet
 *       503:
 *         description: The backend cannot be reached or did not answer the auth checks in time
 *       504:
 *         description: The backend did not respond
 */
export async function GET(event: RequestEvent) {
  return proxy(event, 'GET');
}

export async function HEAD(event: RequestEvent) {
  return proxy(event, 'HEAD');
}

async function proxy(event: RequestEvent, method: 'GET' | 'HEAD') {
  try {
    return await proxyRegionArchive(event, '/regions/world-archive', 'world.pmtiles', method);
  } catch (e) {
    return handleError(e);
  }
}
