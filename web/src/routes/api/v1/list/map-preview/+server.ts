import { MAP_MAX_POLYLINES } from "#lib/config/map.ts";
import type { ListMapPreview, ListMapTrail } from "#lib/models/list_map.ts";
import { Collection } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import type Client from "pocketbase";
import { z } from "zod";

const id = z.string().regex(/^[a-zA-Z0-9]{15}$/);
const input = z.object({ list_ids: z.array(id).max(30) });
const filterBatch = 100;
const maxLineBytes = 1024 * 1024;
const lineBatch = 8;

// Keep each filter within PocketBase's expression and byte limits.
async function records<T extends { id: string }>(pb: Client, collection: Collection, ids: string[], fields: string, condition?: string) {
    const result = new Map<string, T>();
    for (let i = 0; i < ids.length; i += filterBatch) {
        const group = ids.slice(i, i + filterBatch).map(id => pb.filter("id = {:id}", { id })).join(" || ");
        const filter = condition ? `(${group}) && ${condition}` : group;
        const rows = await pb.collection(collection).getFullList<T>({ filter, fields, requestKey: null });
        for (const row of rows) result.set(row.id, row);
    }
    return result;
}

async function previewLines(pb: Client, visible: string[]) {
    const lines = new Map<string, string>();
    if (!(MAP_MAX_POLYLINES > 0)) return lines;
    // Find nonempty lines without transferring their geometry. A single
    // PocketBase row may contain 5 MiB, so read the actual lines in small batches.
    const candidates: string[] = [];
    for (let i = 0; i < visible.length && candidates.length < MAP_MAX_POLYLINES; i += filterBatch) {
        const group = visible.slice(i, i + filterBatch);
        const available = await records(pb, Collection.trails, group, "id", 'polyline != ""');
        candidates.push(...group.filter(id => available.has(id)).slice(0, MAP_MAX_POLYLINES - candidates.length));
    }
    let remaining = maxLineBytes;
    let readBytes = 0;
    for (let i = 0; i < candidates.length; i += lineBatch) {
        const batch = candidates.slice(i, i + lineBatch);
        const rows = await records<{ id: string; polyline: string }>(pb, Collection.trails, batch, "id,polyline");
        for (const id of batch) {
            const line = rows.get(id)?.polyline;
            if (!line) continue;
            readBytes += line.length;
            // Encoded polylines are ASCII: one byte per character.
            if (line.length > remaining || /[^?-~]/.test(line)) continue;
            lines.set(id, line);
            remaining -= line.length;
            if (!remaining) return lines;
        }
        // Avoid fetching batch after batch of oversized lines.
        if (readBytes >= lineBatch * maxLineBytes) break;
    }
    return lines;
}

async function preview(pb: Client, ids: string[]): Promise<ListMapPreview> {
    const lists = await records<{ id: string; trails: string[] }>(pb, Collection.lists, ids, "id,trails");
    const memberships = new Map<string, string[]>();
    const omitted = new Set<string>();
    for (const listId of ids) {
        const refs = lists.get(listId)?.trails ?? [];
        if (refs.some(ref => !id.safeParse(ref).success)) {
            omitted.add(listId);
            continue;
        }
        for (const ref of new Set(refs)) {
            const members = memberships.get(ref) ?? [];
            members.push(listId);
            memberships.set(ref, members);
        }
    }

    // As in the list detail, only the viewer's readable trails may contribute
    // geometry. A relation in a public list does not grant trail access.
    const points = await records<Pick<ListMapTrail, "id" | "lat" | "lon">>(
        pb, Collection.trails, [...memberships.keys()], "id,lat,lon",
    );
    const visible: string[] = [];
    for (const [id, listIds] of memberships) {
        const point = points.get(id);
        if (!point) continue; // Hidden trails must not affect list visibility.
        if (Number.isFinite(point.lat) && Number.isFinite(point.lon)
            && Math.abs(point.lat) <= 90 && Math.abs(point.lon) <= 180) {
            visible.push(id);
        } else {
            for (const listId of listIds) omitted.add(listId);
        }
    }
    const lines = await previewLines(pb, visible);
    // PocketBase defaults missing numeric fields to zero. Without a line,
    // this trail cannot be represented, so omit all its list memberships.
    for (const id of visible) {
        const { lat, lon } = points.get(id)!;
        if (!lat && !lon && !lines.has(id)) {
            for (const listId of memberships.get(id)!) omitted.add(listId);
        }
    }
    const trails: ListMapTrail[] = [];
    for (const id of visible) {
        const listIds = memberships.get(id)!.filter(listId => !omitted.has(listId));
        if (!listIds.length) continue;
        const { lat, lon } = points.get(id)!;
        trails.push({ id, lat, lon, listIds, polyline: lines.get(id) });
    }
    return { trails, omittedLists: omitted.size > 0 };
}

/**
 * @swagger
 * /api/v1/list/map-preview:
 *   post:
 *     summary: Preview locally available trails of visible lists in list order
 *     tags: [Lists]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [list_ids]
 *             properties:
 *               list_ids:
 *                 type: array
 *                 maxItems: 30
 *                 items: { type: string, pattern: '^[a-zA-Z0-9]{15}$' }
 *     responses:
 *       200:
 *         description: Unique trails with optional precision-5 lines up to the configured map limit and 1 MiB of encoded lines per response
 *         content:
 *           application/json:
 *             schema:
 *               type: object
 *               required: [trails, omittedLists]
 *               properties:
 *                 omittedLists: { type: boolean, description: One or more lists could not be mapped in full }
 *                 trails:
 *                   type: array
 *                   items:
 *                     type: object
 *                     required: [id, listIds, lat, lon]
 *                     properties:
 *                       id: { type: string }
 *                       listIds: { type: array, items: { type: string } }
 *                       lat: { type: number }
 *                       lon: { type: number }
 *                       polyline: { type: string }
 *       400:
 *         description: Invalid list IDs or page size
 *       503:
 *         description: Preview unavailable
 */
export async function POST({ request, locals }: RequestEvent) {
    const parsed = input.safeParse(await request.json().catch(() => null));
    if (!parsed.success) return Response.json({ message: "Invalid list IDs" }, { status: 400 });
    try {
        const data = await preview(locals.pb, [...new Set(parsed.data.list_ids)]);
        return Response.json(data, { headers: { "Cache-Control": "private, no-store" } });
    } catch {
        return Response.json({ message: "List preview unavailable" }, { status: 503 });
    }
}
