import { handleError } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * @swagger
 * /api/v1/plugin-system/plugins:
 *   get:
 *     summary: List installed plugins
 *     description: Refreshes the plugin cache and lists locally installed plugin providers with runtime status and manifest metadata.
 *     tags:
 *       - Plugins
 *     responses:
 *       200:
 *         description: Installed plugin providers
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 items:
 *                   type: array
 *                   items:
 *                     type: object
 *                     properties:
 *                       id:
 *                         type: string
 *                       type:
 *                         type: string
 *                       name:
 *                         type: string
 *                       version:
 *                         type: string
 *                       runtime:
 *                         type: string
 *                       capabilities:
 *                         type: array
 *                         items:
 *                           type: string
 *                       send:
 *                         type: object
 *                         description: Normalized send support. Omitted when no supported send contract can be resolved. Older hosts may omit this descriptor for v1 plugins.
 *                         required: [protocol, waypoints]
 *                         properties:
 *                           protocol:
 *                             type: string
 *                             enum: [v1, v2]
 *                           waypoints:
 *                             type: boolean
 *                       status:
 *                         type: string
 *                         enum: [available, disabled, error]
 *                       setupErrorCode:
 *                         type: string
 *                         enum: [setup_failed, manifest_missing, manifest_unreadable, manifest_invalid, runtime_entrypoint_invalid, runtime_entrypoint_missing, runtime_entrypoint_unreadable]
 *                       error:
 *                         type: string
 *                         description: Raw setup diagnostic. Only returned to superusers; other callers receive an empty value and should use setupErrorCode instead.
 *                       manifest:
 *                         type: object
 *       401:
 *         description: Unauthorized
 *       500:
 *         description: Internal Server Error
 */
export async function GET(event: RequestEvent) {
    try {
        const r = await event.locals.pb.send("/plugins", {
            method: "GET",
        });
        return Response.json(r);
    } catch (e: any) {
        return handleError(e);
    }
}
