import type { Block } from "#lib/models/block.ts";
import { APIError } from "#lib/util/api_util.ts";
import type { ListResult } from "pocketbase";

type Fetch = (url: RequestInfo | URL, config?: RequestInit) => Promise<Response>;

const ACTOR_ID = /^[a-z0-9]{15}$/;
// Code the server puts in data.blocked.code when the per-user cap is reached.
const LIMIT_CODE = "block_limit";
const BLOCK_CREATED = /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(\.\d+)?Z$/;

/** The server refused a block because the user reached the block limit. */
export class BlockLimitError extends Error {
    constructor() {
        super(LIMIT_CODE);
        this.name = "BlockLimitError";
    }
}

async function failure(r: Response) {
    const response = await r.json().catch(() => ({}));
    return new APIError(r.status, response.message, response.detail);
}

/**
 * One page of the viewer's blocks, newest first. Pass the last row of the
 * previous page as `after` to continue: unlike a page number this stays
 * correct when rows were removed in between.
 */
export async function blocks_index(
    perPage: number,
    f: Fetch = fetch,
    after?: Pick<Block, "created" | "id">,
): Promise<ListResult<Block>> {
    const query: Record<string, string> = {
        page: "1",
        perPage: String(perPage),
        sort: "-created,-id",
        expand: "blocked",
    };

    if (after) {
        if (!after.created || !BLOCK_CREATED.test(after.created) || !after.id || !ACTOR_ID.test(after.id)) {
            throw new Error("Invalid block cursor");
        }
        query.filter = `(created < "${after.created}" || (created = "${after.created}" && id < "${after.id}"))`;
    }

    const r = await f("/api/v1/block?" + new URLSearchParams(query), { method: "GET" });
    if (!r.ok) {
        throw await failure(r);
    }

    return await r.json();
}

/** The viewer's block on an actor, or null when the actor is not blocked. */
export async function blocks_for(actorId: string, f: Fetch = fetch): Promise<Block | null> {
    if (!ACTOR_ID.test(actorId)) {
        return null;
    }

    const r = await f("/api/v1/block?" + new URLSearchParams({
        page: "1",
        perPage: "1",
        filter: `blocked = "${actorId}"`,
    }), { method: "GET" });
    if (!r.ok) {
        throw await failure(r);
    }

    const response: ListResult<Block> = await r.json();
    return response.items[0] ?? null;
}

export async function blocks_create(blocked: string, f: Fetch = fetch): Promise<Block> {
    const r = await f("/api/v1/block", {
        method: "PUT",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ blocked }),
    });

    if (!r.ok) {
        const response = await r.json().catch(() => ({}));
        if (r.status === 400 && response?.data?.blocked?.code === LIMIT_CODE) {
            throw new BlockLimitError();
        }
        throw new APIError(r.status, response.message, response.detail);
    }

    return await r.json();
}

export async function blocks_delete(block: Pick<Block, "id">, f: Fetch = fetch): Promise<void> {
    const r = await f("/api/v1/block/" + block.id, { method: "DELETE" });

    if (!r.ok) {
        throw await failure(r);
    }
}
