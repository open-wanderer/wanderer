import { describe, expect, it } from "vitest";
import type Client from "pocketbase";
import { connectedInstanceDomains, timelinePage, type TimelinePage } from "./feed_timeline";

type Row = { id: string; created: string; [key: string]: unknown };

function fakePb(data: Record<string, Row[]>, follows: { domain: string }[] = [], instance = true) {
    const calls: { collection: string; filter: string }[] = [];
    const pb = {
        filter(raw: string, params: Record<string, unknown>) {
            return raw.replace(/\{:(\w+)\}/g, (_, k) => JSON.stringify(params[k]));
        },
        collection(name: string) {
            return {
                async getList(_page: number, perPage: number, opts: { filter: string }) {
                    calls.push({ collection: name, filter: opts.filter });
                    if (name === "activitypub_actors") {
                        return { items: instance ? [{ id: "instanceactor00" }] : [] };
                    }
                    const cursor = opts.filter.match(/created < "([^"]+)".*id < "([^"]+)"/);
                    const after = (r: Row) =>
                        !cursor || r.created < cursor[1] || (r.created === cursor[1] && r.id < cursor[2]);
                    const domains = [...opts.filter.matchAll(/author\.domain = "([^"]+)"/g)].map((m) => m[1]);
                    const rows = (data[name] ?? [])
                        .filter(after)
                        .filter((r) => !r.domain || domains.includes(r.domain as string))
                        .sort((a, b) => (a.created !== b.created ? (a.created < b.created ? 1 : -1) : a.id < b.id ? 1 : -1))
                        .slice(0, perPage);
                    return { items: rows };
                },
                async getFullList(opts: { filter: string }) {
                    calls.push({ collection: name, filter: opts.filter });
                    return follows.map((f) => ({ expand: { followee: { domain: f.domain } } }));
                },
            };
        },
    };
    return { pb: pb as unknown as Client, calls };
}

const at = (minute: number) => `2026-12-16 10:${String(minute).padStart(2, "0")}:00.000Z`;
/** A row of the timeline view with the summit log it points to. */
const logRow = (id: string, created: string) => ({ id, created, expand: { log: { id, created, text: `log ${id}` } } });

describe("timelinePage", () => {
    it("merges trails, lists and summit logs newest first and pages with a cursor", async () => {
        const { pb } = fakePb({
            trails: [{ id: "t1", created: at(50) }, { id: "t2", created: at(20) }],
            lists: [{ id: "l1", created: at(40) }],
            timeline_summit_logs: [logRow("s1", at(45)), logRow("s2", at(10))],
        });

        const first = await timelinePage(pb, "local", 3);
        expect(first.items.map((i) => i.id)).toEqual(["trail:t1", "summit_log:s1", "list:l1"]);
        expect(first.items[1]).toMatchObject({ type: "summit_log", item: "s1", created: at(45), expand: { item: { text: "log s1" } } });
        expect(first.next).toBe(`${at(40)}|l1`);

        const second = await timelinePage(pb, "local", 3, first.next!);
        expect(second.items.map((i) => i.id)).toEqual(["trail:t2", "summit_log:s2"]);
        expect(second.next).toBeNull();
    });

    it("pages through items created in the same millisecond without losing any", async () => {
        const { pb } = fakePb({
            trails: [{ id: "ta", created: at(30) }, { id: "tc", created: at(30) }],
            lists: [{ id: "lb", created: at(30) }],
            timeline_summit_logs: [logRow("sd", at(30))],
        });

        const seen: string[] = [];
        let next: string | null | undefined;
        do {
            const page: TimelinePage = await timelinePage(pb, "local", 1, next ?? undefined);
            seen.push(...page.items.map((i) => i.id));
            next = page.next;
        } while (next);
        expect(seen).toEqual(["trail:tc", "trail:ta", "summit_log:sd", "list:lb"]);
    });

    it("rejects a cursor it did not issue", async () => {
        const { pb } = fakePb({});
        await expect(timelinePage(pb, "local", 5, at(10))).rejects.toThrow();
    });

    it("reads only public content by local authors in the local scope", async () => {
        const { pb, calls } = fakePb({});
        await timelinePage(pb, "local", 5);
        const filters = Object.fromEntries(calls.map((c) => [c.collection, c.filter]));
        expect(filters.trails).toBe("public = true && author.is_local = true");
        expect(filters.lists).toBe("public = true && author.is_local = true");
        expect(filters.timeline_summit_logs).toBe("author.is_local = true");
        expect(filters.summit_logs).toBeUndefined();
    });

    it("limits the connected scope to the domains of accepted instance follows", async () => {
        const { pb, calls } = fakePb({}, [{ domain: "b.example" }, { domain: "a.example" }, { domain: "a.example" }]);
        await timelinePage(pb, "connected", 5);
        const trails = calls.find((c) => c.collection === "trails")!;
        expect(trails.filter).toBe('public = true && author.is_local = false && (author.domain = "a.example" || author.domain = "b.example")');
        const follows = calls.find((c) => c.collection === "follows")!;
        expect(follows.filter).toBe('follower = "instanceactor00" && status = "accepted"');
    });

    it("splits many connected domains over filters PocketBase accepts and still pages newest first", async () => {
        const domains = Array.from({ length: 200 }, (_, i) => `peer-${String(i).padStart(3, "0")}.example`);
        const trails = domains.map((domain, i) => ({ id: `t${String(i).padStart(3, "0")}`, created: at(i % 60), domain }));
        const { pb, calls } = fakePb({ trails }, domains.map((domain) => ({ domain })));

        const seen: string[] = [];
        let next: string | undefined;
        do {
            const page: TimelinePage = await timelinePage(pb, "connected", 7, next);
            seen.push(...page.items.map((i) => i.item));
            next = page.next ?? undefined;
        } while (next);

        const newestFirst = [...trails].sort((a, b) => (`${a.created}|${a.id}` < `${b.created}|${b.id}` ? 1 : -1));
        expect(seen).toEqual(newestFirst.map((t) => t.id));
        expect(Math.max(...calls.map((c) => Buffer.byteLength(c.filter)))).toBeLessThanOrEqual(3500);
    });

    it("returns an empty page without reading content when no instance is connected", async () => {
        const { pb, calls } = fakePb({ trails: [{ id: "t1", created: at(1) }] });
        expect(await timelinePage(pb, "connected", 5)).toEqual({ items: [], next: null });
        expect(calls.some((c) => c.collection === "trails")).toBe(false);
    });

    it("has no connected domains without a local instance actor", async () => {
        const { pb } = fakePb({}, [{ domain: "a.example" }], false);
        expect(await connectedInstanceDomains(pb)).toEqual([]);
    });
});
