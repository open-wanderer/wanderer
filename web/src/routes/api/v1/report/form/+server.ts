import { ReportCreateSchema } from '#lib/models/api/report_schema.ts';
import { Collection, handleError } from '#lib/util/api_util.ts';
import type { RequestEvent } from '@sveltejs/kit';

/**
 * @swagger
 * /api/v1/report/form:
 *   put:
 *     summary: Report content
 *     description: Reports a trail, list, summit log, comment or profile for the admins of this server. Only the target, the category, the comment, one image and the choice to forward the report are taken from the request. A forward is sent only when the author's server is another one and everything the report names is public. The request body is limited to 11 MiB.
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
 *             $ref: '#/components/schemas/ReportInput'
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
 *         description: >-
 *           Bad Request. A refused report carries a code. data.report.code is one of
 *           target_unavailable, own_content, report_rate_limited or report_duplicate.
 *           data.attachment.code is validation_invalid_mime_type or validation_file_size_limit.
 *           data.comment.code is validation_max_text_constraint or validation_required.
 *           A request that the proxy itself refuses answers invalid_params with the failed fields in detail.
 *       401:
 *         description: Unauthorized
 *       413:
 *         description: The request body is larger than 11 MiB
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
            forward: incoming.get("forward") === "true" ? "true" : undefined,
        });

        // Only the validated fields and the first image are forwarded, so the client
        // can't set the columns the server owns.
        const form = new FormData();
        form.set("target_kind", safeData.target_kind);
        form.set("target_id", safeData.target_id);
        form.set("category", safeData.category);
        form.set("comment", safeData.comment);
        if (safeData.forward) form.set("forward", "true");
        const attachment = incoming.getAll("attachment").find((part): part is File => part instanceof File && part.size > 0);
        if (attachment) form.set("attachment", attachment, attachment.name);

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
