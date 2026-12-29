import { describe, expect, it, vi } from "vitest";
import type Client from "pocketbase";
import type { FeedItem } from "#lib/models/feed.ts";
import type { List } from "#lib/models/list.ts";
import { withListPreviews } from "./list_previews";

function fakePb(visible: string[], fail = false) {
    const requests: string[] = [];
    const pb = {
        filter(raw: string, params: Record<string, unknown>) {
            return raw.replace(/\{:(\w+)\}/g, (_, k) => JSON.stringify(params[k]));
        },
        collection() {
            return {
                async getFullList(opts: { filter: string }) {
                    requests.push(opts.filter);
                    if (fail) {
                        throw new Error("offline");
                    }
                    const asked = [...opts.filter.matchAll(/"(\w+)"/g)].map((m) => m[1]);
                    return asked.filter((id) => visible.includes(id)).map((id) => ({ id, name: id }));
                },
            };
        },
    };
    return { pb: pb as unknown as Client, requests };
}

function listEntry(id: string, trails: string[]): FeedItem {
    return { id, type: "list", item: id, expand: { item: { id, name: id, trails } } } as unknown as FeedItem;
}

const listOf = (entry: FeedItem) => entry.expand.item as List;
const previewOf = (entry: FeedItem) => (listOf(entry).preview_trails ?? []).map((t) => t.id);

describe("withListPreviews", () => {
    it("previews the first visible trails of every list in list order with one request", async () => {
        const { pb, requests } = fakePb(["a", "c", "d", "e", "f", "x"]);
        const items = [listEntry("l1", ["a", "b", "c", "d", "e", "f"]), listEntry("l2", ["x"])];

        await withListPreviews(pb, items);

        expect(requests).toHaveLength(1);
        expect(previewOf(items[0])).toEqual(["a", "c", "d", "e"]);
        expect(previewOf(items[1])).toEqual(["x"]);
        expect(items.map((entry) => listOf(entry).expand?.trails)).toEqual([undefined, undefined]);
    });

    it("previews every list of a page with more trails than one filter may name", async () => {
        const trailsOf = (l: number) => Array.from({ length: 8 }, (_, t) => `trail${String(l * 8 + t).padStart(10, "0")}`);
        const items = Array.from({ length: 50 }, (_, l) => listEntry(`l${l}`, trailsOf(l)));
        const { pb, requests } = fakePb(items.flatMap((_, l) => trailsOf(l)));

        await withListPreviews(pb, items);

        expect(items.map(previewOf)).toEqual(items.map((_, l) => trailsOf(l).slice(0, 4)));
        for (const filter of requests) {
            expect(Buffer.byteLength(filter)).toBeLessThanOrEqual(3500);
            expect(filter.split(" || ").length).toBeLessThanOrEqual(200);
        }
    });

    it("leaves pages without list trails alone", async () => {
        const { pb, requests } = fakePb([]);
        const trail = { id: "t1", type: "trail", item: "t1", expand: { item: { id: "t1" } } } as unknown as FeedItem;

        await withListPreviews(pb, [trail, listEntry("l1", [])]);

        expect(requests).toHaveLength(0);
    });

    it("keeps the entries without previews when the request fails", async () => {
        const { pb } = fakePb([], true);
        vi.spyOn(console, "warn").mockImplementation(() => {});
        const items = [listEntry("l1", ["a"])];

        await withListPreviews(pb, items);

        expect(previewOf(items[0])).toEqual([]);
    });

    it("skips lists the viewer can no longer read", async () => {
        const { pb } = fakePb(["a"]);
        // The feed keeps the row of a list whose share was revoked, without the
        // expanded item and, if nothing else is expanded, without expand.
        const revoked = { id: "r1", type: "list", item: "r1" } as unknown as FeedItem;
        const revokedWithActor = { id: "r2", type: "list", item: "r2", expand: { actor: {} } } as unknown as FeedItem;
        const items = [revoked, listEntry("l1", ["a"]), revokedWithActor];

        await withListPreviews(pb, items);

        expect(previewOf(items[1])).toEqual(["a"]);
        expect(revoked.expand).toBeUndefined();
        expect(revokedWithActor.expand).toEqual({ actor: {} });
    });
});
