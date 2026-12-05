import { ASSET_INVENTORY_UNAVAILABLE } from "#lib/models/asset.ts";
import { RecordIdValueSchema } from "#lib/models/api/base_schema.ts";
import { settleOnAbort } from "#lib/server/http.ts";
import type { RequestEvent } from "@sveltejs/kit";

export function assetInventoryUnavailable(headers?: HeadersInit): Response {
    return Response.json({ message: ASSET_INVENTORY_UNAVAILABLE }, { status: 503, headers });
}

export interface InventoryRead {
    signal: AbortSignal;
    fetch: typeof fetch;
}

export async function withPhotoInventoryDeadline<T>(event: RequestEvent, read: (inventory: InventoryRead) => Promise<T>): Promise<T> {
    const stop = new AbortController();
    const signal = AbortSignal.any([event.request.signal, AbortSignal.timeout(10_000), stop.signal]);
    const requests = new Set<Request>();
    const fetchInventory: typeof fetch = (input, init) => {
        signal.throwIfAborted();
        // Keep the Request (including its dependent signal) alive until
        // PocketBase finishes reading the body. Otherwise adapter-node's
        // fetch wrapper can lose the abort link when the Request is collected.
        const request = new Request(input, { ...init, signal });
        requests.add(request);
        return event.fetch(request);
    };
    try {
        signal.throwIfAborted();
        return await settleOnAbort(Promise.resolve().then(() => read({ signal, fetch: fetchInventory })), signal);
    } finally {
        // Abort any other batches still running if one failed.
        stop.abort();
        requests.clear();
    }
}

// Seek by immutable ID within the authorized scope. An offset can skip
// continuously visible rows when an earlier row is deleted, even if a new
// row keeps the total unchanged. Each count only describes the current tail;
// this is not an atomic snapshot.
export async function readAuthorizedInventory<T extends { id?: string }>(
    event: RequestEvent,
    collection: string,
    options: { filter: string; expand?: string },
    inventory: InventoryRead,
): Promise<T[]> {
    const batch = 500;
    const records: T[] = [];
    let after: string | undefined;
    for (;;) {
        inventory.signal.throwIfAborted();
        const filter = after === undefined ? options.filter
            : `(${options.filter}) && ${event.locals.pb.filter("id > {:after}", { after })}`;
        const result = await event.locals.pb.collection(collection).getList<T>(1, batch, {
            filter, sort: "id", expand: options.expand,
            query: { share: event.url.searchParams.get("share") ?? undefined },
            ...inventory, requestKey: null,
        });
        if (!Array.isArray(result?.items) || result.page !== 1 || result.perPage !== batch ||
            !Number.isSafeInteger(result.totalItems) || result.totalItems < 0 ||
            result.totalPages !== Math.ceil(result.totalItems / batch) ||
            result.items.length !== Math.min(batch, result.totalItems)) {
            throw new Error("Inconsistent inventory page");
        }
        for (const record of result.items) {
            const id = RecordIdValueSchema.safeParse(record?.id);
            if (!id.success || (after !== undefined && id.data <= after)) {
                throw new Error("Invalid or out-of-order inventory record");
            }
            after = id.data;
            records.push(record);
        }
        // PocketBase counts and lists concurrently. A full page cannot
        // confirm that no higher IDs remain, even when COUNT equals batch.
        if (result.items.length < batch) return records;
    }
}
