import { createRawSnippet, flushSync, mount, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { feed_index, feed_timeline } from "#lib/stores/feed_store.ts";
import HomeFeed from "./home_feed.svelte";

vi.mock("$app/env/public", () => ({ PUBLIC_POCKETBASE_URL: "https://a.example", PUBLIC_MAP_MAX_POLYLINES: undefined, PUBLIC_PRIVATE_INSTANCE: undefined }));
vi.mock("#lib/stores/theme_store.ts", async () => { const { writable } = await import("svelte/store"); return { theme: writable("light") }; });
vi.mock("#lib/stores/feed_store.ts", () => ({
    feed_index: vi.fn(),
    feed_timeline: vi.fn(async () => ({ items: [], next: null })),
    feed_people: vi.fn(async () => []),
}));
// Vitest cannot load the styles of these components. No entries are shown here.
vi.mock("./home_feed.svelte?svelte&type=style&lang.css", () => ({}));
vi.mock("./feed_spine.svelte", () => ({ default: () => {} }));

beforeEach(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
    vi.stubGlobal("matchMedia", () => ({ matches: false, addEventListener() {}, removeEventListener() {} }));
    vi.stubGlobal("IntersectionObserver", class { observe() {} disconnect() {} });
});

afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
    document.body.replaceChildren();
});

it("offers to retry the user's feed when its first page could not be loaded", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    vi.mocked(feed_index).mockRejectedValueOnce(new Error("offline"));
    vi.mocked(feed_index).mockResolvedValueOnce({ items: [], page: 1, perPage: 10, totalItems: 0, totalPages: 0 });
    const target = document.body.appendChild(document.createElement("div"));
    const component = mount(HomeFeed, {
        target,
        props: {
            username: "tester",
            actor: "a1",
            feed: null,
            connected: false,
            settings: { privacy: { nearby: "off" } } as any,
            searchBar: createRawSnippet(() => ({ render: () => "<span></span>" })),
        },
    });
    try {
        flushSync();
        expect(target.querySelector("#home-tab-following")?.getAttribute("aria-selected")).toBe("true");
        await vi.waitFor(() => expect(target.textContent).toContain(messages["feed-load-failed"]));
        expect(target.textContent).not.toContain(messages["feed-empty-following"]);

        target.querySelector<HTMLButtonElement>(".load-more-button")!.click();
        await vi.waitFor(() => expect(target.textContent).toContain(messages["feed-empty-following"]));

        expect(vi.mocked(feed_index).mock.calls.map(([page]) => page)).toEqual([1, 1]);
        expect(feed_timeline).not.toHaveBeenCalled();
    } finally {
        await unmount(component);
    }
});
