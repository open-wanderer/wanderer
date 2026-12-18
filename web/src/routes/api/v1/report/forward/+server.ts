import { REPORT_KINDS } from '#lib/models/report.ts';
import { handleError } from '#lib/util/api_util.ts';
import type { RequestEvent } from '@sveltejs/kit';
import { z } from 'zod';

const ReportForwardQuerySchema = z.object({
    kind: z.enum(REPORT_KINDS),
    id: z.string().length(15),
});

/**
 * @swagger
 * /api/v1/report/forward:
 *   get:
 *     summary: Find the server a report could be forwarded to
 *     description: Returns the host of the server that owns the reported content when a report on it can be forwarded there. The host is empty when it can't be forwarded.
 *     tags:
 *       - Reports
 *     parameters:
 *       - in: query
 *         name: kind
 *         required: true
 *         description: Kind of the reported content
 *         schema:
 *           type: string
 *           enum: [trail, list, summit_log, comment, actor]
 *       - in: query
 *         name: id
 *         required: true
 *         description: Id of the reported content
 *         schema:
 *           type: string
 *           minLength: 15
 *           maxLength: 15
 *     responses:
 *       200:
 *         description: The host the report could be forwarded to, empty when it can't be forwarded
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 host:
 *                   type: string
 *       400:
 *         description: Bad Request. The kind is unknown or the id is malformed.
 *       401:
 *         description: Unauthorized
 *       500:
 *         description: Internal Server Error
 */
export async function GET(event: RequestEvent) {
    try {
        if (!event.locals.user) {
            return Response.json({ message: "Unauthorized" }, { status: 401 });
        }

        const { kind, id } = ReportForwardQuerySchema.parse({
            kind: event.url.searchParams.get("kind"),
            id: event.url.searchParams.get("id"),
        });

        const r = await event.locals.pb.send("/report/forward-host", { query: { kind, id } });

        return Response.json({ host: typeof r?.host === "string" ? r.host : "" });
    } catch (e) {
        return handleError(e)
    }
}
