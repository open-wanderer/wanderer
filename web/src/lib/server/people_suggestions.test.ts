import { describe, expect, it } from "vitest";
import type Client from "pocketbase";
import { peopleSuggestions } from "./people_suggestions";

function fakePb(candidates: string[], privateUsers: string[] = [], trailCounts: Record<string, number> = {}) {
    const calls: { collection: string; filter: string; sort?: string }[] = [];
    const pb = {
        filter(raw: string, params: Record<string, unknown>) {
            return raw.replace(/\{:(\w+)\}/g, (_, k) => JSON.stringify(params[k]));
        },
        collection(name: string) {
            return {
                async getFullList(opts: { filter: string }) {
                    calls.push({ collection: name, filter: opts.filter });
                    const asked = [...opts.filter.matchAll(/id = "([^"]+)"/g)].map((m) => m[1]);
                    return asked.filter((id) => !privateUsers.includes(id)).map((id) => ({ id }));
                },
                async getList(_page: number, _perPage: number, opts: { filter: string; sort?: string }) {
                    calls.push({ collection: name, filter: opts.filter, sort: opts.sort });
                    if (name === "activitypub_actors") {
                        return { items: candidates.map((id) => ({ id, user: `user-${id}` })) };
                    }
                    const author = opts.filter.match(/author = "([^"]+)"/)![1];
                    return { items: [], totalItems: trailCounts[author] ?? 1 };
                },
            };
        },
    };
    return { pb: pb as unknown as Client, calls };
}

describe("peopleSuggestions", () => {
    it("asks only for local people with a public trail that the viewer neither is nor follows", async () => {
        const { pb, calls } = fakePb([]);
        await peopleSuggestions(pb, "me");
        const actors = calls.find((c) => c.collection === "activitypub_actors")!;
        expect(actors.filter).toBe(
            'is_local = true && actor_type = "person" && id != "me" && trails_via_author.public ?= true' +
                ' && follows_via_followee.follower != "me"',
        );
        expect(actors.sort).toBe("@random");
        expect(actors.filter).not.toContain("@collection");
    });

    it("does not look up privacy when there are no candidates", async () => {
        const { pb, calls } = fakePb([]);
        expect(await peopleSuggestions(pb, "me")).toEqual([]);
        expect(calls.some((c) => c.collection === "users_anonymous")).toBe(false);
    });

    it("leaves out private accounts and stops at the limit", async () => {
        const { pb, calls } = fakePb(["a", "b", "c", "d", "e"], ["user-b", "user-d"], { a: 4, c: 1, e: 7 });
        const suggestions = await peopleSuggestions(pb, "me", 2);
        expect(suggestions).toEqual([
            { actor: { id: "a", user: "user-a" }, publicTrails: 4 },
            { actor: { id: "c", user: "user-c" }, publicTrails: 1 },
        ]);
        const privacy = calls.find((c) => c.collection === "users_anonymous")!;
        expect(privacy.filter).toBe(
            'private = false && (id = "user-a" || id = "user-b" || id = "user-c" || id = "user-d" || id = "user-e")',
        );
        expect(calls.filter((c) => c.collection === "trails")).toHaveLength(2);
    });

    it("returns fewer suggestions when there are not enough candidates", async () => {
        const { pb } = fakePb(["a", "b"], ["user-a"]);
        expect(await peopleSuggestions(pb, "me")).toEqual([{ actor: { id: "b", user: "user-b" }, publicTrails: 1 }]);
    });
});
