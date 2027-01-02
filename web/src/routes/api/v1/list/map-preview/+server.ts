import { MAP_MAX_POLYLINES } from "#lib/config/map.ts";
import { clusterMarkers, fitZoom } from "#lib/server/list_clusters.ts";
import type { ListMapOverview, ListMapPreview, ListMapTrail } from "#lib/models/list_map.ts";
import { Collection } from "#lib/util/api_util.ts";
import type { RequestEvent } from "@sveltejs/kit";
import type Client from "pocketbase";
import { z } from "zod";
import { isTrailSearchBounds, type TrailSearchBounds } from "#lib/util/trail_search_util.ts";

const id = z.string().regex(/^[a-zA-Z0-9]{15}$/);
const searchInput = z.object({
    q: z.string(),
    filter: z.string(),
    sort: z.array(z.string().regex(/^(created|name):(asc|desc)$/)).max(1),
    viewport: z.custom<TrailSearchBounds>(isTrailSearchBounds).optional(),
    zoom: z.number().min(-2).max(30).optional(),
    fit: z.tuple([z.number().positive(), z.number().positive()]).optional(),
});
const input = z.union([z.object({ list_ids: z.array(id).max(30) }).strict(), searchInput.strict()]);
type Candidates = {
    bounds: ListMapOverview["bounds"];
    ids: string[];
};
type Projection = {
    lists: Record<string, string[]>;
    points: Record<string, { lat: number; lon: number; hasLine: boolean }>;
};
const filterBatch = 100;
const maxLineBytes = 1024 * 1024;
const lineBatch = 8;

// Keep each filter within PocketBase's expression and byte limits.
async function records<T extends { id: string }>(pb: Client, collection: Collection, ids: string[], fields: string, signal: AbortSignal, condition?: string) {
    const result = new Map<string, T>();
    for (let i = 0; i < ids.length; i += filterBatch) {
        const group = ids.slice(i, i + filterBatch).map(id => pb.filter("id = {:id}", { id })).join(" || ");
        const filter = condition ? `(${group}) && ${condition}` : group;
        signal.throwIfAborted();
        const rows = await pb.collection(collection).getFullList<T>({ filter, fields, requestKey: null, signal });
        for (const row of rows) result.set(row.id, row);
    }
    return result;
}

async function previewLines(pb: Client, visible: string[], signal: AbortSignal, projection?: Projection) {
    const lines = new Map<string, string>();
    if (!(MAP_MAX_POLYLINES > 0)) return lines;
    // Find nonempty lines without transferring their geometry. A single
    // PocketBase row may contain 5 MiB, so read the actual lines in small batches.
    const candidates: string[] = [];
    for (let i = 0; i < visible.length && candidates.length < MAP_MAX_POLYLINES; i += filterBatch) {
        const group = visible.slice(i, i + filterBatch);
        const available = projection ? undefined : await records(pb, Collection.trails, group, "id", signal, 'polyline != ""');
        candidates.push(...group.filter(id => projection ? projection.points[id]?.hasLine : available?.has(id))
            .slice(0, MAP_MAX_POLYLINES - candidates.length));
    }
    let remaining = maxLineBytes;
    let readBytes = 0;
    for (let i = 0; i < candidates.length; i += lineBatch) {
        const batch = candidates.slice(i, i + lineBatch);
        const rows = await records<{ id: string; polyline: string }>(pb, Collection.trails, batch, "id,polyline", signal);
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

async function preview(pb: Client, ids: string[], signal: AbortSignal, projection?: Projection): Promise<ListMapPreview> {
    const lists = projection ? undefined : await records<{ id: string; trails: string[] }>(pb, Collection.lists, ids, "id,trails", signal);
    const memberships = new Map<string, string[]>();
    const omitted = new Set<string>();
    for (const listId of ids) {
        const refs = projection?.lists[listId] ?? lists?.get(listId)?.trails ?? [];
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
    const points = projection ? new Map(Object.entries(projection.points)) : await records<Pick<ListMapTrail, "id" | "lat" | "lon">>(
        pb, Collection.trails, [...memberships.keys()], "id,lat,lon", signal,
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
    const lines = await previewLines(pb, visible, signal, projection);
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

async function overview({ locals, request }: RequestEvent, search: z.infer<typeof searchInput>): Promise<ListMapOverview> {
    const { viewport, filter, q, sort } = search;
    const { signal } = request;
    const { ids, bounds } = await locals.pb.send<Candidates>("/lists/map", {
        method: "POST", requestKey: null, signal,
        body: viewport ? { bounds: [viewport.southWest.lng, viewport.southWest.lat,
            viewport.northEast.lng, viewport.northEast.lat] } : {},
    });
    if (!ids.length) return { bounds, hits: [], trails: [], omittedLists: false };
    signal.throwIfAborted();
    const { hits }: Pick<ListMapOverview, "hits"> = await locals.ms.index("lists").search(q, {
        filter: [filter, `id IN ${JSON.stringify(ids)}`].filter(Boolean),
        sort, limit: 1000, attributesToRetrieve: ["id", "name", "author_name", "iri"],
    });
    if (!hits.length) return { bounds, hits, trails: [], omittedLists: false };
    signal.throwIfAborted();
    const projection = await locals.pb.send<Projection>("/lists/map", {
        method: "POST", requestKey: null, signal, body: { ids: hits.map(hit => hit.id) },
    });
    const readable = hits.filter(hit => Object.hasOwn(projection.lists, hit.id));
    const data = await preview(locals.pb, readable.map(hit => hit.id), signal, projection);
    const zoom = search.zoom ?? (search.fit && fitZoom(bounds, search.fit));
    const result = zoom === undefined ? data : clusterMarkers(data, zoom, viewport);
    return { ...result, hits: readable, bounds };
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
 *             oneOf:
 *               - required: [list_ids]
 *               - required: [q, filter, sort]
 *             properties:
 *               q: { type: string }
 *               zoom: { type: number, minimum: -2, maximum: 30, description: Group remaining markers at this map zoom }
 *               fit: { type: array, minItems: 2, maxItems: 2, items: { type: number }, description: Initial map width and height in CSS pixels if zoom is unknown }
 *               filter: { type: string }
 *               sort: { type: array, items: { type: string } }
 *               viewport:
 *                 type: object
 *                 required: [northEast, southWest]
 *                 properties:
 *                   northEast: { type: object, required: [lat, lng], properties: { lat: { type: number }, lng: { type: number } } }
 *                   southWest: { type: object, required: [lat, lng], properties: { lat: { type: number }, lng: { type: number } } }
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
 *                 clusterZoom: { type: integer, description: Zoom level used for marker clustering }
 *                 mappedListIds: { type: array, items: { type: string }, description: Lists represented before marker aggregation }
 *                 clusters:
 *                   type: array
 *                   items:
 *                     type: object
 *                     properties:
 *                       lat: { type: number }
 *                       lon: { type: number }
 *                       count: { type: integer }
 *                       expansionZoom: { type: integer }
 *                 bounds: { type: array, nullable: true, description: "Initial west, south, east and north for search previews", items: { type: number } }
 *                 hits:
 *                   type: array
 *                   description: Ordered list summaries for search previews (up to 1000)
 *                   items:
 *                     type: object
 *                     properties:
 *                       id: { type: string }
 *                       name: { type: string }
 *                       author_name: { type: string }
 *                       iri: { type: string }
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
export async function POST(event: RequestEvent) {
    const { request, locals } = event;
    const parsed = input.safeParse(await request.json().catch(() => null));
    if (!parsed.success) return Response.json({ message: "Invalid list preview request" }, { status: 400 });
    try {
        const data = "list_ids" in parsed.data
            ? await preview(locals.pb, [...new Set(parsed.data.list_ids)], request.signal)
            : await overview(event, parsed.data);
        return Response.json(data, { headers: { "Cache-Control": "private, no-store" } });
    } catch {
        return Response.json({ message: "List preview unavailable" }, { status: 503 });
    }
}
