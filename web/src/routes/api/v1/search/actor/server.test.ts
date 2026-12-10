import type { RequestEvent } from "@sveltejs/kit";
import type { Meilisearch } from "meilisearch";
import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ getActorResponseForHandle: vi.fn() }));
vi.mock("#lib/util/activitypub_server_util.ts", () => ({ getActorResponseForHandle: mocks.getActorResponseForHandle }));

import { wrapBlockAware } from "#lib/server/block_filter.ts";
import { GET } from "./+server";

const BLOCKED = "bbbbbbbbbbbbbbb";
const FRIEND = "fffffffffffffff";
const HANDLE = "@riley@remote.example";

const actor = (id: string) => ({
    id,
    domain: "remote.example",
    is_local: false,
    preferred_username: "riley",
    username: "Riley",
    iri: "https://remote.example/users/riley",
    icon: "",
});

function request(options: { blocks?: string[]; search?: string } = {}) {
    const search = vi.fn(async () => ({ hits: [{ id: "from-registry" }] }));
    const getFullList = vi.fn(async () => (options.blocks ?? []).map((blocked) => ({ blocked })));
    const event = {
        url: new URL(`http://localhost/api/v1/search/actor?q=${encodeURIComponent(options.search ?? HANDLE)}`),
        locals: {
            user: { id: "viewer" },
            pb: { collection: vi.fn(() => ({ getFullList })), authStore: { record: null } },
        },
    } as unknown as RequestEvent;
    // The registry search goes through the same wrapper as in production.
    event.locals.ms = wrapBlockAware({ index: vi.fn(() => ({ search })) } as unknown as Meilisearch, event);
    return { event, search };
}

beforeEach(() => {
    mocks.getActorResponseForHandle.mockReset();
});

describe("actor search by full handle", () => {
    it("answers with the actor the handle names", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: actor(FRIEND) });
        const { event, search } = request({ blocks: [BLOCKED] });

        const body = await (await GET(event)).json();

        expect(body.hits.map((hit: { id: string }) => hit.id)).toEqual([FRIEND]);
        expect(search).not.toHaveBeenCalled();
    });

    it("does not return an actor the viewer blocks and answers from the filtered registry search", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: actor(BLOCKED) });
        const { event, search } = request({ blocks: [BLOCKED] });

        const response = await GET(event);
        const body = await response.json();

        expect(JSON.stringify(body)).not.toContain(BLOCKED);
        expect(body.hits).toEqual([{ id: "from-registry" }]);
        expect(search).toHaveBeenCalledExactlyOnceWith(HANDLE, { filter: [`id NOT IN ['${BLOCKED}']`], limit: 3 });
    });

    it("does not answer when the viewer's blocks cannot be read", async () => {
        mocks.getActorResponseForHandle.mockResolvedValue({ actor: actor(FRIEND) });
        const { event } = request();
        (event.locals.pb as unknown as { collection: () => unknown }).collection = () => ({
            getFullList: async () => {
                throw new Error("down");
            },
        });

        const response = await GET(event);

        expect(response.status).toBe(500);
    });
});
