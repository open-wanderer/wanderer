import { createView, type TrailTableView } from "#lib/models/api/trail_table_view_schema.ts";
import { handleError } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import { checkAccount } from "./account";

/**
 * @swagger
 * /api/v1/trail-table-views:
 *   parameters:
 *     - {in: header, name: X-Expected-User, description: Expected account ID, schema: {type: string}}
 *   get:
 *     summary: List the current user's private trail table views
 *     tags: [Trails]
 *     responses:
 *       200:
 *         description: Views ordered by name
 *         content:
 *           application/json:
 *             schema:
 *               type: array
 *               items: {$ref: '#/components/schemas/TrailTableView'}
 *       401: {description: Unauthorized}
 *       412: {description: Signed-in account changed}
 *   post:
 *     summary: Save a new private table view
 *     tags: [Trails]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema: {$ref: '#/components/schemas/TrailTableViewInput'}
 *     responses:
 *       201:
 *         description: Created view
 *         content:
 *           application/json:
 *             schema: {$ref: '#/components/schemas/TrailTableView'}
 *       400: {description: Invalid input or duplicate name}
 *       401: {description: Unauthorized}
 *       412: {description: Signed-in account changed}
 *       415: {description: JSON required}
 *       500: {description: Unable to save view}
 */
export async function GET({ locals: { pb, user }, request, fetch }: RequestEvent) {
    if (!user) return Response.json({ message: "Unauthorized" }, { status: 401 });
    const mismatch = checkAccount(request, user.id);
    if (mismatch) return mismatch;
    try {
        const views = await pb.collection("trail_table_views").getFullList<TrailTableView>({
            filter: pb.filter("user = {:user}", { user: user.id }),
            sort: "name,id", requestKey: null, fetch,
        });
        return Response.json(views, { headers: { "Cache-Control": "private, no-store" } });
    } catch (error) {
        return handleError(error);
    }
}

export async function POST({ locals: { pb, user }, request, fetch }: RequestEvent) {
    if (!user) return Response.json({ message: "Unauthorized" }, { status: 401 });
    const mismatch = checkAccount(request, user.id);
    if (mismatch) return mismatch;
    if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
        return Response.json({ message: "JSON required" }, { status: 415 });
    }
    try {
        const body = createView.parse(await request.json());
        const view = await pb.send<TrailTableView>("/trail-table-views", {
            method: "POST", body: JSON.stringify(body), fetch, requestKey: null,
        });
        return Response.json(view, { status: 201 });
    } catch (error) {
        return handleError(error);
    }
}
