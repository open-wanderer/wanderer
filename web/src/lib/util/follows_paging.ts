export type FollowsPage<T> = { items: T[]; page: number; next?: string | null };

// Most requests one scroll may spend looking for a visible item. The backend
// leaves blocked actors out of a page, so a page can come back empty while the
// collection goes on.
export const MAX_FOLLOW_PAGE_REQUESTS = 10;

// Appends the next page to the list. A page that adds nothing although the
// collection goes on is followed by the page after it right away: an empty
// list has no height, so no scroll event would ever ask for more.
// `isCurrent` turns false once the page shows another list; the loop then stops
// and returns undefined so the caller drops the result.
export async function loadFollowsPages<T, L extends FollowsPage<T>>(
    list: L,
    fetchNext: (current: L) => Promise<L>,
    hasMore: (current: L) => boolean,
    isCurrent: () => boolean,
): Promise<L | undefined> {
    let current = list;
    for (let requests = 0; requests < MAX_FOLLOW_PAGE_REQUESTS; requests++) {
        const next = await fetchNext(current);
        if (!isCurrent()) return undefined;
        current = { ...next, items: [...current.items, ...next.items] };
        if (next.items.length > 0 || !hasMore(current)) break;
    }
    return current;
}
