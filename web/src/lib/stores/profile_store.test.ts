import { get } from "svelte/store";
import { afterEach, describe, expect, it, vi } from "vitest";
import { comments, comments_index } from "./comment_store";
import { list, lists_show } from "./list_store";
import {
    profile_feed_index,
    profile_follows_index,
    profile_lists_index,
    profile_stats_index,
    profile_trails_index,
} from "./profile_store";
import { trail, trails_show } from "./trail_store";

describe("profile statistics requests", () => {
    it("bypasses browser caches because the response depends on authentication", async () => {
        const request = vi.fn(
            async (
                _url: RequestInfo | URL,
                _config?: RequestInit,
            ): Promise<Response> =>
                new Response(JSON.stringify([]), {
                    status: 200,
                    headers: { "Content-Type": "application/json" },
                }),
        );

        await profile_stats_index(
            "@hiker",
            {
                startDate: "2026-08-01",
                endDate: "2026-08-31",
                category: [],
                subcategory: [],
            },
            request,
        );

        expect(request).toHaveBeenCalledOnce();
        expect(request.mock.calls[0][1]).toMatchObject({
            method: "GET",
            cache: "no-store",
        });
    });
});

describe("profile follows requests", () => {
    function respondWith(items: string[], next = "") {
        return async (): Promise<Response> =>
            new Response(
                JSON.stringify({
                    page: 1,
                    perPage: items.length,
                    totalItems: 10,
                    totalPages: 5,
                    items: items.map((id) => ({ id })),
                    next,
                }),
                { status: 200, headers: { "Content-Type": "application/json" } },
            );
    }

    it("returns only the requested page, whatever else was loaded before", async () => {
        await profile_follows_index("@hiker", "following", 1, respondWith(["following-1"]));
        const followers = await profile_follows_index(
            "@hiker",
            "followers",
            2,
            respondWith(["followers-2"], "https://remote.example/followers?page=3"),
            "https://remote.example/followers?page=2",
        );

        expect(followers.items.map((a) => a.id)).toEqual(["followers-2"]);
        expect(followers.next).toBe("https://remote.example/followers?page=3");
    });
});

describe("reveal option on the blocked-state loaders", () => {
    const blockedId = "aaaaaaaaaaaaaaa";

    function respondWith(body: unknown) {
        return vi.fn(
            async (_url: RequestInfo | URL, _config?: RequestInit): Promise<Response> =>
                new Response(JSON.stringify(body), {
                    status: 200,
                    headers: { "Content-Type": "application/json" },
                }),
        );
    }

    const searchBody = { page: 1, totalPages: 1, hits: [] };
    const trailFilter = { q: "", sort: "created", sortOrder: "-" } as never;
    const listFilter = { q: "", sort: "created", sortOrder: "-" } as never;
    const summitFilter = { category: [], subcategory: [] } as never;

    afterEach(() => {
        vi.unstubAllGlobals();
    });

    it("profile trails and lists put the blocked actor id on the POST URL and keep the body", async () => {
        const plainTrails = respondWith(searchBody);
        const revealedTrails = respondWith(searchBody);
        await profile_trails_index("@hiker", trailFilter, 1, 5, plainTrails);
        await profile_trails_index("@hiker", trailFilter, 1, 5, revealedTrails, { showBlocked: blockedId });

        expect(plainTrails.mock.calls[0][0]).toBe("/api/v1/profile/@hiker/trails");
        expect(revealedTrails.mock.calls[0][0]).toBe(`/api/v1/profile/@hiker/trails?show_blocked=${blockedId}`);
        expect(revealedTrails.mock.calls[0][1]).toEqual(plainTrails.mock.calls[0][1]);
        expect(revealedTrails.mock.calls[0][1]?.headers).toEqual({ "Content-Type": "application/json" });

        const plainLists = respondWith(searchBody);
        const revealedLists = respondWith(searchBody);
        await profile_lists_index("@hiker", listFilter, 1, 5, plainLists);
        await profile_lists_index("@hiker", listFilter, 1, 5, revealedLists, { showBlocked: blockedId });

        expect(plainLists.mock.calls[0][0]).toBe("/api/v1/profile/@hiker/lists");
        expect(revealedLists.mock.calls[0][0]).toBe(`/api/v1/profile/@hiker/lists?show_blocked=${blockedId}`);
        expect(revealedLists.mock.calls[0][1]).toEqual(plainLists.mock.calls[0][1]);
    });

    it("profile feed and stats add show_blocked with the revealed actor id only when asked", async () => {
        const plainFeed = respondWith({ items: [] });
        const revealedFeed = respondWith({ items: [] });
        await profile_feed_index("@hiker", 1, 10, plainFeed);
        await profile_feed_index("@hiker", 1, 10, revealedFeed, { showBlocked: blockedId });

        const plainFeedParams = new URL(String(plainFeed.mock.calls[0][0]), "http://x").searchParams;
        const revealedFeedParams = new URL(String(revealedFeed.mock.calls[0][0]), "http://x").searchParams;
        expect(plainFeedParams.has("show_blocked")).toBe(false);
        expect(revealedFeedParams.get("show_blocked")).toBe(blockedId);
        revealedFeedParams.delete("show_blocked");
        expect(revealedFeedParams.toString()).toBe(plainFeedParams.toString());

        const plainStats = respondWith([]);
        const revealedStats = respondWith([]);
        await profile_stats_index("@hiker", summitFilter, plainStats);
        await profile_stats_index("@hiker", summitFilter, revealedStats, { showBlocked: blockedId });

        const plainStatsParams = new URL(String(plainStats.mock.calls[0][0]), "http://x").searchParams;
        const revealedStatsParams = new URL(String(revealedStats.mock.calls[0][0]), "http://x").searchParams;
        expect(plainStatsParams.has("show_blocked")).toBe(false);
        expect(revealedStatsParams.get("show_blocked")).toBe(blockedId);
        revealedStatsParams.delete("show_blocked");
        expect(revealedStatsParams.toString()).toBe(plainStatsParams.toString());
    });

    it("trails_show adds show_blocked with the revealed actor id only when asked and does not keep it in the trail store", async () => {
        const plain = respondWith({ id: "t", expand: {} });
        const revealed = respondWith({ id: "t", expand: {} });
        await trails_show("t", undefined, undefined, "none", plain);
        const shown = await trails_show("t", undefined, undefined, "none", revealed, { showBlocked: blockedId });

        const plainParams = new URL(String(plain.mock.calls[0][0]), "http://x").searchParams;
        const revealedParams = new URL(String(revealed.mock.calls[0][0]), "http://x").searchParams;
        expect(plainParams.has("show_blocked")).toBe(false);
        expect(revealedParams.get("show_blocked")).toBe(blockedId);
        revealedParams.delete("show_blocked");
        expect(revealedParams.toString()).toBe(plainParams.toString());
        expect(JSON.stringify(get(trail))).not.toContain("show_blocked");
        expect(JSON.stringify(shown)).not.toContain("show_blocked");
    });

    it("lists_show adds show_blocked with the revealed actor id only when asked and does not keep it in the list store", async () => {
        const plain = respondWith({ id: "l", expand: {} });
        const revealed = respondWith({ id: "l", expand: {} });
        await lists_show("l", undefined, plain);
        await lists_show("l", undefined, revealed, { showBlocked: blockedId });

        const plainParams = new URL(String(plain.mock.calls[0][0]), "http://x").searchParams;
        const revealedParams = new URL(String(revealed.mock.calls[0][0]), "http://x").searchParams;
        expect(plainParams.has("show_blocked")).toBe(false);
        expect(revealedParams.get("show_blocked")).toBe(blockedId);
        revealedParams.delete("show_blocked");
        expect(revealedParams.toString()).toBe(plainParams.toString());
        expect(JSON.stringify(get(list))).not.toContain("show_blocked");
    });

    it("comments_index adds show_blocked with the revealed actor id only when asked and does not keep it in the comments store", async () => {
        const fetchMock = respondWith({ items: [{ id: "c" }] });
        vi.stubGlobal("fetch", fetchMock);

        await comments_index("t");
        await comments_index("t", { showBlocked: blockedId });

        const plainParams = new URL(String(fetchMock.mock.calls[0][0]), "http://x").searchParams;
        const revealedParams = new URL(String(fetchMock.mock.calls[1][0]), "http://x").searchParams;
        expect(plainParams.has("show_blocked")).toBe(false);
        expect(revealedParams.get("show_blocked")).toBe(blockedId);
        revealedParams.delete("show_blocked");
        expect(revealedParams.toString()).toBe(plainParams.toString());
        expect(JSON.stringify(get(comments))).not.toContain("show_blocked");
    });
});
