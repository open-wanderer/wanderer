import { isHttpError } from "@sveltejs/kit";
import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
    profile_show: vi.fn(),
    follows_a_b: vi.fn(),
    blocks_for: vi.fn(),
    profile_lists_index: vi.fn(),
    profile_feed_index: vi.fn(),
    profile_trails_index: vi.fn(),
    profile_stats_index: vi.fn(),
    profile_follows_index: vi.fn(),
    categories_index: vi.fn(),
}));
vi.mock("#lib/stores/profile_store.ts", () => ({
    profile_show: mocks.profile_show,
    profile_lists_index: mocks.profile_lists_index,
    profile_feed_index: mocks.profile_feed_index,
    profile_trails_index: mocks.profile_trails_index,
    profile_stats_index: mocks.profile_stats_index,
    profile_follows_index: mocks.profile_follows_index,
}));
vi.mock("#lib/stores/follow_store.ts", () => ({ follows_a_b: mocks.follows_a_b }));
vi.mock("#lib/stores/block_store.ts", () => ({ blocks_for: mocks.blocks_for }));
vi.mock("#lib/stores/category_store.ts", () => ({ categories_index: mocks.categories_index }));
vi.mock("#lib/stores/category_preference_store.ts", () => ({ category_preferences_index: mocks.categories_index }));
vi.mock("#lib/stores/subcategory_store.ts", () => ({ subcategories_index: mocks.categories_index }));
vi.mock("#lib/stores/subcategory_preference_store.ts", () => ({ subcategory_preferences_index: mocks.categories_index }));

import { APIError } from "#lib/util/api_util.ts";
import { load as layoutLoad } from "./+layout.server.ts";
import { load as indexLoad } from "./+page.ts";
import { load as statsLoad } from "./stats/+page.ts";
import { load as trailsLoad } from "./trails/+page.ts";
import { load as usersLoad } from "./users/[type]/+page.ts";

const suspended = { id: "actor0000000001", suspended: true, username: "demo", preferredUsername: "demo" };
const active = { id: "actor0000000001", username: "Demo Name", preferredUsername: "demo" };
const actor = { id: "actor0000000001", is_local: true };

beforeEach(() => {
    for (const mock of Object.values(mocks)) mock.mockReset();
    mocks.follows_a_b.mockResolvedValue(null);
    mocks.blocks_for.mockResolvedValue(null);
});

describe("layout loader", () => {
    const event = (user: { actor?: string } | null) => ({
        params: { handle: "@demo@wanderer.test" },
        locals: { user },
        fetch: vi.fn(),
    }) as never;

    it("asks neither for a follow nor for a block of a suspended profile", async () => {
        mocks.profile_show.mockResolvedValue({ profile: suspended, actor });

        const data = await layoutLoad(event({ actor: "viewer000000001" }));

        expect(data).toEqual({ profile: suspended, isOwnProfile: false, follow: null, block: null, actor });
        expect(mocks.follows_a_b).not.toHaveBeenCalled();
        expect(mocks.blocks_for).not.toHaveBeenCalled();
    });

    it("still looks up the follow of an active profile", async () => {
        mocks.profile_show.mockResolvedValue({ profile: active, actor });

        await layoutLoad(event({ actor: "viewer000000001" }));

        expect(mocks.follows_a_b).toHaveBeenCalledOnce();
    });

    it("returns the block the profile's actor carries without asking for the viewer's blocks", async () => {
        const viewer_block = { id: "block000000001", created: "2026-12-01 10:00:00.000Z" };
        mocks.profile_show.mockResolvedValue({ profile: active, actor: { ...actor, viewer_block } });

        const data = await layoutLoad(event({ actor: "viewer000000001" }));

        expect(data).toMatchObject({ block: viewer_block, isOwnProfile: false });
        expect(mocks.blocks_for).not.toHaveBeenCalled();
    });

    it("returns no block for an actor without one", async () => {
        mocks.profile_show.mockResolvedValue({ profile: active, actor });

        const data = await layoutLoad(event({ actor: "viewer000000001" }));

        expect(data).toMatchObject({ block: null });
        expect(mocks.blocks_for).not.toHaveBeenCalled();
    });

    it("returns no block for a signed-out visitor and for the own profile", async () => {
        const viewer_block = { id: "block000000001", created: "2026-12-01 10:00:00.000Z" };
        mocks.profile_show.mockResolvedValue({ profile: active, actor: { ...actor, viewer_block } });

        expect(await layoutLoad(event(null))).toMatchObject({ block: null });
        expect(await layoutLoad(event({ actor: active.id }))).toMatchObject({ block: null, isOwnProfile: true });
    });
});

describe("loaders of the pages below a suspended profile", () => {
    const params = { handle: "@demo@wanderer.test", type: "followers" };
    const event = (profile: object) => ({
        params,
        fetch: vi.fn(),
        parent: vi.fn(async () => ({ profile, actor, user: null })),
        setHeaders: vi.fn(),
    }) as never;

    // Every store that would ask the server rejects, as the server does for a suspended account.
    beforeEach(() => {
        const refusal = new APIError(403, "This content is not available.", { status: 403, data: { content: { code: "suspended" } } });
        for (const name of ["profile_lists_index", "profile_feed_index", "profile_trails_index", "profile_stats_index", "profile_follows_index", "categories_index"] as const) {
            mocks[name].mockRejectedValue(refusal);
        }
    });

    it("returns empty data instead of failing, and fetches nothing", async () => {
        expect(await indexLoad(event(suspended))).toMatchObject({ lists: [], feed: { items: [] } });
        expect(await statsLoad(event(suspended))).toMatchObject({ activities: [] });
        expect(await trailsLoad(event(suspended))).toMatchObject({ trails: { items: [] } });
        expect(await usersLoad(event(suspended))).toMatchObject({ follows: { items: [], totalItems: 0 } });

        for (const name of ["profile_lists_index", "profile_feed_index", "profile_trails_index", "profile_stats_index", "profile_follows_index", "categories_index"] as const) {
            expect(mocks[name], name).not.toHaveBeenCalled();
        }
    });

    it("still fetches for an active profile", async () => {
        mocks.categories_index.mockResolvedValue(undefined);
        mocks.profile_follows_index.mockResolvedValue({ items: [{ id: "a" }] });
        mocks.profile_lists_index.mockResolvedValue({ items: [] });
        mocks.profile_feed_index.mockResolvedValue({ items: [] });
        mocks.profile_trails_index.mockResolvedValue({ items: [] });
        mocks.profile_stats_index.mockResolvedValue([]);

        expect(await usersLoad(event(active))).toEqual({ follows: { items: [{ id: "a" }] } });
        await indexLoad(event(active));
        await trailsLoad(event(active));
        await statsLoad(event(active));
        expect(mocks.profile_lists_index).toHaveBeenCalledOnce();
        expect(mocks.profile_trails_index).toHaveBeenCalledOnce();
        expect(mocks.profile_stats_index).toHaveBeenCalledOnce();
    });

    it("keeps the error page for a failing follower list of an active profile", async () => {
        const failure = await Promise.resolve(usersLoad(event(active))).catch((e) => e);

        expect(isHttpError(failure, 403)).toBe(true);
    });
});
