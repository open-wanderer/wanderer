import { flushSync, mount, unmount } from "svelte";
import { fromStore, writable } from "svelte/store";
import { addMessages, init } from "svelte-i18n";
import { expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import Page from "./+page.svelte";

const lists = vi.hoisted(() => [] as { trails: { id: string }[] }[]);

vi.mock("$app/state", () => ({ page: { params: { handle: "@anna" } } }));
vi.mock("#lib/stores/profile_store.ts", () => ({ profile_trails_index: vi.fn() }));
// Records each list that is created with the trails it is given.
vi.mock("#lib/components/trail/trail_list.svelte", () => ({
    default: (_anchor: unknown, props: { trails: { id: string }[] }) => {
        lists.push(props);
    },
}));

const load = (user: string | null, author: string, trail: string) => ({
    user: user ? { id: user } : null,
    filter: { author },
    trails: { hits: {}, items: [{ id: trail }], page: 1, totalPages: 1 },
});
const shown = () => lists.map((list) => list.trails.map((trail) => trail.id));

it("starts a new trail list for another viewer or profile only", async () => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
    const data = writable(load("u1", "a1", "private"));
    const current = fromStore(data);
    const component = mount(Page, { target: document.body, props: { get data() { return current.current; } } as never });
    flushSync();
    expect(shown()).toEqual([["private"]]);

    // A refresh for the same viewer, as after following, keeps the list and its filter.
    data.set(load("u1", "a1", "refreshed"));
    flushSync();
    expect(lists).toHaveLength(1);

    data.set(load(null, "a1", "public"));
    flushSync();
    expect(shown()[1]).toEqual(["public"]);

    data.set(load(null, "a2", "other"));
    flushSync();
    expect(shown()[2]).toEqual(["other"]);
    await unmount(component);
});
