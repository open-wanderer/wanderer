import type { Block } from "#lib/models/block.ts";
import type { Trail } from "#lib/models/trail.ts";
import { blocks_for } from "#lib/stores/block_store.ts";
import { trails_show } from "#lib/stores/trail_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import { remoteContentError } from "#lib/util/remote_content_error.ts";
import { error } from "@sveltejs/kit";

type Fetch = (url: RequestInfo | URL, config?: RequestInit) => Promise<Response>;

type TrailLoadEvent = {
    params: Record<string, string | undefined>;
    url: URL;
    fetch: Fetch;
    parent: () => Promise<{ user?: { actor?: string } | null }>;
};

/**
 * Loads the trail a direct link points at together with the viewer's block on
 * its author, which the page needs to show the blocked notice. Only the
 * viewer's own blocks are readable, so nobody else sees the lookup. An
 * API failure becomes the matching error page; other failures are rethrown.
 */
export async function loadTrailWithBlock(event: TrailLoadEvent): Promise<{ trail: Trail; block: Block | null }> {
    const { params, url, fetch } = event;
    try {
        const trail = await trails_show(params.id!, params.handle, url.searchParams.get("share") ?? undefined, "track", fetch);

        const { user } = await event.parent();
        const block = user?.actor && trail.author !== user.actor ? await blocks_for(trail.author, fetch) : null;

        return { trail, block };
    } catch (e) {
        if (e instanceof APIError) {
            const { status, message, ...properties } = remoteContentError(e);
            error(status, message, properties);
        }
        throw e;
    }
}
