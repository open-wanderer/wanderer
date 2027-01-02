import { List, type ListFilter } from "#lib/models/list.ts";
import type { ListMapOverview } from "#lib/models/list_map.ts";
import type { TrailSearchBounds } from "#lib/util/trail_search_util.ts";
import type { Trail } from "#lib/models/trail.ts";
import { APIError } from "#lib/util/api_util.ts";
import type { Hits } from "meilisearch";
import { type AuthRecord, type ListResult, type RecordModel } from "pocketbase";
import { get, writable, type Writable } from "svelte/store";
import type { ListSearchResult } from "./search_store";
import { fetchDisplayRoute } from "./trail_store";
import { currentUser } from "./user_store";
import { objectToFormData } from "#lib/util/file_util.ts";

let lists: List[] = []
export const list: Writable<List | null> = writable(null)
export const listTrail: Writable<Trail | null> = writable(null);

export async function lists_index(filter?: ListFilter, page: number = 1, perPage: number = 5,
    f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch) {
    const user = get(currentUser)

    const filterText = filter ? buildFilterText(user, filter) : ""

    const r = await f('/api/v1/list?' + new URLSearchParams({
        sort: `${filter?.sortOrder ?? "-"}${filter?.sort ?? "name"}`,
        perPage: perPage.toString(),
        page: page.toString(),
        filter: filterText,
    }), {
        method: 'GET',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const fetchedLists: ListResult<List> = await r.json();

    const result = page > 1 ? [...lists, ...fetchedLists.items] : fetchedLists.items

    lists = result;

    return { ...fetchedLists, items: result };
}


/** The most recently created lists by author. */
export async function lists_recent(author: string, size: number, f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch): Promise<List[]> {
    const r = await f('/api/v1/list?' + new URLSearchParams({
        filter: `author="${author.replace(/[^A-Za-z0-9]/g, "")}"`,
        sort: "-created",
        perPage: size.toString(),
    }), { method: 'GET' })
    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }
    const response: ListResult<List> = await r.json();
    return response.items;
}

function searchOptions(filter: ListFilter) {
    return {
        filter: buildSearchFilterText(get(currentUser), filter),
        sort: filter.sort && filter.sortOrder ? [`${filter.sort}:${filter.sortOrder === "+" ? "asc" : "desc"}`] : [],
    };
}

async function searchLists(filter: ListFilter, page: number, perPage: number, f: typeof fetch, ids?: string[]) {
    const options = searchOptions(filter);

    let r = await f("/api/v1/search/lists", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
            q: filter.q,
            options: {
                ...options,
                filter: ids ? [options.filter, `id IN ${JSON.stringify(ids)}`].filter(Boolean) : options.filter,
                hitsPerPage: perPage,
                page: page
            }
        }),
    });

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    return await r.json() as { page: number, totalPages: number, totalHits: number, hits: Hits<ListSearchResult> };

}

// The overview owns its pages. A viewport search already ranked all matching
// IDs, so only fetch the card fields for the requested slice.
export async function lists_search_page(filter: ListFilter, page: number, size: number, f: typeof fetch, ids?: string[]) {
    if (!ids) {
        const result = await searchLists(filter, page, size, f);
        return { ...result, items: await searchResultToLists(result.hits), incomplete: false };
    }
    const slice = ids.slice((page - 1) * size, page * size);
    const hits = slice.length ? (await searchLists(filter, 1, size, f, slice)).hits : [];
    const order = new Map(slice.map((id, index) => [id, index]));
    hits.sort((a, b) => order.get(a.id)! - order.get(b.id)!);
    return { items: await searchResultToLists(hits), page, totalPages: Math.ceil(ids.length / size),
        hits, totalHits: ids.length, incomplete: hits.length !== slice.length };
}

export async function lists_map_preview(filter: ListFilter, signal: AbortSignal, viewport?: TrailSearchBounds): Promise<ListMapOverview> {
    const response = await fetch("/api/v1/list/map-preview", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ q: filter.q, ...searchOptions(filter), viewport }),
        signal,
    });
    if (!response.ok) throw new Error("List preview unavailable");
    return response.json();
}

export async function lists_show(id: string, handle?: string, fetcher: typeof fetch = fetch, signal?: AbortSignal) {
    const f: typeof fetch = signal ? (url, options) => fetcher(url, { ...options, signal }) : fetcher;
    const r = await f(`/api/v1/list/${id}?` + new URLSearchParams({
        expand: "author,trails,trails.author,trails.category,trails.subcategory,trails.subcategory.category,trails.tags,list_share_via_list.actor",
        ...(handle ? { handle } : {})
    }), {
        method: 'GET',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail ?? response.data)
    }

    const response = await r.json()

    for (const trail of response.expand?.trails ?? []) {
        signal?.throwIfAborted();
        trail.expand = { ...(trail.expand ?? {}), ...(await fetchDisplayRoute(trail, "trails", f)) };
    }

    signal?.throwIfAborted();
    list.set(response);

    return response;

}

export async function lists_create(list: List, avatar?: File) {
    const user = get(currentUser)
    if (!user) {
        throw Error("Unauthenticated")
    }
    list.author = user.actor;

    const formData = objectToFormData(list, ["expand"])

    if (avatar) {
        formData.append("avatar", avatar);
    }

    let r = await fetch('/api/v1/list/form', {
        method: 'PUT',
        body: formData,
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const model: List = await r.json();

    return model;
}

export async function lists_update(list: List, avatar?: File) {

    const formData = objectToFormData(list, [ "expand" ])

    if (avatar) {
        formData.append("avatar", avatar);
    }

    let r = await fetch('/api/v1/list/form/' + list.id, {
        method: 'POST',
        body: formData,
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const model: List = await r.json();
    return model;
}

export async function lists_add_trail(list: List, trail: Trail) {
    const r = await fetch('/api/v1/list/' + list.id, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            "trails+": trail.id
        }),
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const model: List = await r.json();

    return model;
}

export async function lists_remove_trail(list: List, trail: Trail) {
    const r = await fetch('/api/v1/list/' + list.id, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
            "trails-": trail.id
        }),
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }

    const model: List = await r.json();

    return model;
}

export async function lists_delete(list: List) {
    const r = await fetch('/api/v1/list/' + list.id, {
        method: 'DELETE',
    })

    if (!r.ok) {
        const response = await r.json();
        throw new APIError(r.status, response.message, response.detail)
    }
}


function buildFilterText(user: AuthRecord | undefined, filter: ListFilter): string {
    let filterText = `(name~"${filter.q}"||description~"${filter.q}")`
    if (filter.author?.length) {
        filterText += `&&author="${filter.author}"`
    }
    if (user) {
        if (filter.public === false && filter.shared === false) {
            filterText += `&&author="${user.id}"`
        } else if (filter.public === true && filter.shared === false) {
            filterText += `&&(public=true||list_share_via_list.user!="${user.id}"||author="${user.id}")`
        } else if (filter.public === false && filter.shared === true) {
            filterText += `&&(public=false||list_share_via_list.user="${user.id}"||author="${user.id}")`
        }
    }
    return filterText
}

function buildSearchFilterText(user: AuthRecord, filter: ListFilter): string {
    let filterText: string = "";

    if (filter.author?.length) {
        filterText += `author = ${filter.author}`
    }

    if (filter.public !== undefined || filter.shared !== undefined) {
        if (filterText.length) {
            filterText += " AND "
        }
        filterText += "("
        if (filter.public !== undefined) {
            filterText += `(public = ${filter.public}`

            if (!filter.author?.length || filter.author == user?.actor) {
                filterText += ` OR author = ${user?.actor}`
            }
            filterText += ")"
        }

        if (filter.shared !== undefined) {
            if (filter.shared === true) {
                filterText += ` OR shares = ${user?.actor}`
            } else {
                filterText += ` AND NOT shares = ${user?.actor}`

            }
        }
        filterText += ")"
    }

    return filterText
}

export async function searchResultToLists(hits: Hits<ListSearchResult>): Promise<List[]> {
    const lists: List[] = []
    for (const h of hits) {
        const l: List & RecordModel = {
            collectionId: "lists",
            collectionName: "lists",
            updated: new Date(h.created * 1000).toISOString(),
            author: h.author,
            name: h.name,
            public: h.public,
            description: h.description,
            id: h.id,
            trails: Array(h.trails).fill("000000000000000"),
            avatar: h.avatar,
            elevation_gain: h.elevation_gain,
            elevation_loss: h.elevation_loss,
            distance: h.distance,
            duration: h.duration,
            iri: h.iri,
            expand: {
                author: {
                    icon: h.author_avatar,
                    id: h.author,
                    preferred_username: h.author_name,
                } as any,
                list_share_via_list: h.shares?.map(s => ({
                    permission: "view",
                    list: h.id,
                    actor: s,
                })),
            }
        }


        lists.push(l)
    }

    return lists
}
