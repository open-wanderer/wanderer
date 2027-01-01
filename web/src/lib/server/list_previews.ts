import type { FeedItem } from "#lib/models/feed.ts";
import type { List } from "#lib/models/list.ts";
import type { Trail } from "#lib/models/trail.ts";
import { Collection } from "#lib/util/api_util.ts";
import type Client from "pocketbase";

/** Trails previewed per list entry. */
export const LIST_PREVIEW_TRAILS = 4;

// Some of the first trails may be hidden from the viewer, so a few more are
// read than are shown.
const CANDIDATES = LIST_PREVIEW_TRAILS * 2;

// PocketBase rejects filters longer than 3500 bytes or with more than 200
// expressions. One id takes about 26 bytes.
const MAX_IDS_PER_REQUEST = 100;

/**
 * Puts the first trails of each list entry, as far as the viewer may see
 * them, into the list's `preview_trails`, in the order of the list. The
 * previews carry only a few trail fields, so they stay out of `expand.trails`,
 * which API clients read as complete trails. The trails of all lists of the
 * page are read together, in as few requests as the filter limit allows. Without the previews the entries still
 * show, so a failed request leaves the items as they are. The feed keeps rows
 * the viewer can no longer read, without the expanded item; they are skipped.
 */
export async function withListPreviews(pb: Client, items: FeedItem[]): Promise<FeedItem[]> {
    const lists = items.flatMap((entry) =>
        entry.type === "list" && entry.expand?.item ? [entry.expand.item as List] : [],
    );
    const ids = [...new Set(lists.flatMap((list) => (list.trails ?? []).slice(0, CANDIDATES)))];
    if (ids.length === 0) {
        return items;
    }

    const groups: string[][] = [];
    for (let i = 0; i < ids.length; i += MAX_IDS_PER_REQUEST) {
        groups.push(ids.slice(i, i + MAX_IDS_PER_REQUEST));
    }
    let trails: Trail[];
    try {
        const pages = await Promise.all(groups.map((group) => pb.collection(Collection.trails).getFullList<Trail>({
            filter: group.map((id) => pb.filter("id = {:id}", { id })).join(" || "),
            expand: "author",
            fields: "id,iri,collectionId,name,distance,elevation_gain,photos,thumbnail,expand.author.preferred_username,expand.author.domain",
            requestKey: null,
        })));
        trails = pages.flat();
    } catch (e) {
        console.warn("list previews failed", e);
        return items;
    }
    const byId = new Map(trails.map((trail) => [trail.id, trail]));

    for (const list of lists) {
        const preview = (list.trails ?? [])
            .slice(0, CANDIDATES)
            .flatMap((id) => byId.get(id) ?? [])
            .slice(0, LIST_PREVIEW_TRAILS);
        list.preview_trails = preview;
    }
    return items;
}
