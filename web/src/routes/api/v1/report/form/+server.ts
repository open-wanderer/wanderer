import { ReportCreateSchema } from '#lib/models/api/report_schema.ts';
import { Collection, handleError } from '#lib/util/api_util.ts';
import type { RequestEvent } from '@sveltejs/kit';

/**
 * @swagger
 * /api/v1/report/form:
 *   put:
 *     summary: Report content
 *     description: Reports a trail for the admins of this server. Only the target, the category and the comment are taken from the request.
 *     tags:
 *       - Reports
 *     parameters:
 *       - in: query
 *         name: share
 *         description: Token of a link share that gives the reporter access to the target
 *         schema:
 *           type: string
 *     requestBody:
 *       required: true
 *       content:
 *         multipart/form-data:
 *           schema:
 *             type: object
 *             required:
 *               - target_kind
 *               - target_id
 *               - category
 *               - comment
 *             properties:
 *               target_kind:
 *                 type: string
 *                 enum: [trail, list, summit_log, comment, actor]
 *               target_id:
 *                 type: string
 *               category:
 *                 type: string
 *                 enum: [spam, illegal, harassment, sexual, other]
 *               comment:
 *                 type: string
 *                 maxLength: 1000
 *     responses:
 *       200:
 *         description: The report was stored
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               properties:
 *                 id:
 *                   type: string
 *       400:
 *         description: Invalid report. data.report.code is target_unavailable when the target can't be reported and own_content for the reporter's own content.
 *       401:
 *         description: Unauthorized
 *       500:
 *         description: Internal Server Error
 */
export async function PUT(event: RequestEvent) {
    try {
        if (!event.locals.user) {
            return Response.json({ message: "Unauthorized" }, { status: 401 });
        }

        const incoming = await event.request.formData();
        const safeData = ReportCreateSchema.parse({
            target_kind: incoming.get("target_kind"),
            target_id: incoming.get("target_id"),
            category: incoming.get("category"),
            comment: incoming.get("comment"),
        });

        // Only the validated fields are forwarded, so the client can't set the
        // columns the server owns.
        const form = new FormData();
        form.set("target_kind", safeData.target_kind);
        form.set("target_id", safeData.target_id);
        form.set("category", safeData.category);
        form.set("comment", safeData.comment);

        const share = event.url.searchParams.get("share");
        const r = await event.locals.pb.collection(Collection.reports).create(form, {
            requestKey: null,
            query: share ? { share } : undefined,
        });

        return Response.json({ id: r.id });
    } catch (e) {
        return handleError(e)
    }
}
