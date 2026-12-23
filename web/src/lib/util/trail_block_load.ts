import type { ViewerBlock } from "#lib/models/block.ts";
import type { Trail } from "#lib/models/trail.ts";
import { trails_show } from "#lib/stores/trail_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import { remoteContentError } from "#lib/util/remote_content_error.ts";
import { error } from "@sveltejs/kit";

type Fetch = (url: RequestInfo | URL, config?: RequestInit) => Promise<Response>;

type TrailLoadEvent = {
    params: Record<string, string | undefined>;
    url: URL;
    fetch: Fetch;
};

/**
 * Loads the trail a direct link points at together with the viewer's block on
 * its author, which the page needs to show the blocked notice. The server
 * reports that block on the record itself, so no further request is made. An
 * API failure becomes the matching error page; other failures are rethrown.
 */
export async function loadTrailWithBlock(event: TrailLoadEvent): Promise<{ trail: Trail; block: ViewerBlock | null }> {
    const { params, url, fetch } = event;
    try {
        const trail = await trails_show(params.id!, params.handle, url.searchParams.get("share") ?? undefined, "track", fetch);

        return { trail, block: trail.viewer_block ?? null };
    } catch (e) {
        if (e instanceof APIError) {
            const { status, message, ...properties } = remoteContentError(e);
            error(status, message, properties);
        }
        throw e;
    }
}
