import { flushSync, mount, unmount } from "svelte";
import { fromStore, writable } from "svelte/store";
import { addMessages, init } from "svelte-i18n";
import { expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import Page from "./+page.svelte";

type User = { id: string; username: string; actor: string };

const state = vi.hoisted(() => ({ page: { data: {} as Record<string, unknown> }, feeds: [] as string[] }));

vi.mock("$app/env/public", () => ({ PUBLIC_DISABLE_SIGNUP: undefined, PUBLIC_PRIVATE_INSTANCE: undefined }));
vi.mock("$app/navigation", () => ({ goto: vi.fn() }));
vi.mock("$app/state", () => ({ page: state.page }));
vi.mock("#lib/stores/search_store.ts", () => ({ searchActors: vi.fn(), searchMulti: vi.fn() }));
vi.mock("#lib/components/base/search.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/home/topo_canvas.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_card.svelte", () => ({ default: () => {} }));
// Records the account each feed is created for.
vi.mock("#lib/components/home/home_feed.svelte", () => ({
    default: (_anchor: unknown, props: { actor: string }) => {
        state.feeds.push(props.actor);
    },
}));

it("starts a new home feed for another account and keeps it for the same one", async () => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
    const load = (user: User) => {
        state.page.data = { user };
        return { user, trails: [], feed: null, about: "", connected: false, instance: null };
    };
    const anna = { id: "u1", username: "anna", actor: "a1" };
    const data = writable(load(anna));
    const current = fromStore(data);
    const component = mount(Page, { target: document.body, props: { get data() { return current.current; } } as never });
    flushSync();
    expect(state.feeds).toEqual(["a1"]);

    data.set(load({ ...anna }));
    flushSync();
    expect(state.feeds).toEqual(["a1"]);

    data.set(load({ id: "u2", username: "ben", actor: "a2" }));
    flushSync();
    expect(state.feeds).toEqual(["a1", "a2"]);
    await unmount(component);
});
