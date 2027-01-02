import { replaceView, revisionQuery, viewId, type TrailTableView } from "#lib/models/api/trail_table_view_schema.ts";
import { handleError } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { checkAccount } from "../account";

/**
 * @swagger
 * /api/v1/trail-table-views/{id}:
 *   parameters:
 *     - {in: header, name: X-Expected-User, description: Expected account ID, schema: {type: string}}
 *     - {in: path, name: id, required: true, schema: {type: string, pattern: '^[a-z0-9]{15}$'}}
 *   get:
 *     summary: Read a private table view
 *     tags: [Trails]
 *     responses:
 *       200:
 *         description: Current view
 *         content:
 *           application/json:
 *             schema: {$ref: '#/components/schemas/TrailTableView'}
 *       400: {description: Invalid view ID}
 *       401: {description: Unauthorized}
 *       404: {description: View not found}
 *       412: {description: Signed-in account changed}
 *   put:
 *     summary: Replace a private table view using its current revision
 *     tags: [Trails]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema: {$ref: '#/components/schemas/TrailTableViewUpdate'}
 *     responses:
 *       200:
 *         description: Saved view with new revision
 *         content:
 *           application/json:
 *             schema: {$ref: '#/components/schemas/TrailTableView'}
 *       400: {description: Invalid input or duplicate name}
 *       401: {description: Unauthorized}
 *       404: {description: View not found}
 *       409: {description: Stale revision}
 *       412: {description: Signed-in account changed}
 *       415: {description: JSON required}
 *       500: {description: Unable to save view}
 *   delete:
 *     summary: Delete a private table view
 *     tags: [Trails]
 *     parameters:
 *       - {in: query, name: revision, required: true, schema: {type: integer, minimum: 1}}
 *     responses:
 *       204: {description: Deleted}
 *       400: {description: Invalid view ID or revision}
 *       401: {description: Unauthorized}
 *       404: {description: View not found}
 *       409: {description: Stale revision}
 *       412: {description: Signed-in account changed}
 */
export async function GET({ locals: { pb, user }, request, params, fetch }: RequestEvent) {
    if (!user) return Response.json({ message: "Unauthorized" }, { status: 401 });
    const mismatch = checkAccount(request, user.id);
    if (mismatch) return mismatch;
    try {
        const view = await pb.collection("trail_table_views").getOne<TrailTableView>(
            viewId.parse(params.id), { fetch, requestKey: null },
        );
        return Response.json(view, { headers: { "Cache-Control": "private, no-store" } });
    } catch (error) {
        return handleError(error);
    }
}

export async function PUT({ locals: { pb, user }, params, request, fetch }: RequestEvent) {
    if (!user) return Response.json({ message: "Unauthorized" }, { status: 401 });
    const mismatch = checkAccount(request, user.id);
    if (mismatch) return mismatch;
    if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
        return Response.json({ message: "JSON required" }, { status: 415 });
    }
    try {
        const id = viewId.parse(params.id);
        const body = replaceView.parse(await request.json());
        const view = await pb.send<TrailTableView>(`/trail-table-views/${id}`, {
            method: "PUT", body: JSON.stringify(body), fetch, requestKey: null,
        });
        return Response.json(view);
    } catch (error) {
        return handleError(error);
    }
}

export async function DELETE({ locals: { pb, user }, request, params, url, fetch }: RequestEvent) {
    if (!user) return Response.json({ message: "Unauthorized" }, { status: 401 });
    const mismatch = checkAccount(request, user.id);
    if (mismatch) return mismatch;
    try {
        const id = viewId.parse(params.id);
        const expected = revisionQuery.parse(url.searchParams.get("revision"));
        await pb.send(`/trail-table-views/${id}`, {
            method: "DELETE", query: { revision: expected }, fetch, requestKey: null,
        });
        return new Response(null, { status: 204 });
    } catch (error) {
        return handleError(error);
    }
}
