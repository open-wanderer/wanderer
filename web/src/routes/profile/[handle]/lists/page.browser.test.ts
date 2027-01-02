import { flushSync, mount, unmount } from "svelte";
import { fromStore, writable } from "svelte/store";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, expect, it, vi } from "vitest";
import type { List } from "#lib/models/list.ts";
import messages from "#lib/i18n/locales/en.json";
import { profile_lists_index } from "#lib/stores/profile_store.ts";
import Page from "./+page.svelte";

vi.mock("$app/env/public", () => ({ PUBLIC_POCKETBASE_URL: "https://a.example" }));
vi.mock("$app/state", () => ({
    page: { params: { handle: "@anna" }, data: { profile: { preferredUsername: "anna" } } },
}));
vi.mock("#lib/stores/profile_store.ts", () => ({ profile_lists_index: vi.fn() }));
vi.mock("#lib/stores/theme_store.ts", async () => {
    const { writable } = await import("svelte/store");
    return { theme: writable("light") };
});

type Result = Awaited<ReturnType<typeof profile_lists_index>>;

const fetchPage = vi.mocked(profile_lists_index);
const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    fetchPage.mockReset();
    vi.restoreAllMocks();
});

function result(names: string[], page = 1, totalPages = 1) {
    const items = names.map((name) => ({ id: name, name, public: false, trails: [] }) as unknown as List);
    return { items, page, totalPages } as Result;
}

/** Mounts the page; the returned function hands it the data of a new load. */
function show(first: Result | null) {
    const data = writable({ lists: first, filter: {}, perPage: 12 });
    const current = fromStore(data);
    mounted.push(mount(Page, { target: document.body, props: { get data() { return current.current; } } as never }));
    flushSync();
    return (lists: Result | null) => {
        data.set({ lists, filter: {}, perPage: 12 });
        flushSync();
    };
}

const names = () => [...document.querySelectorAll("h5")].map((e) => e.textContent?.trim());
const button = () => document.querySelector<HTMLButtonElement>(".profile-lists-more button");

function click() {
    button()!.click();
    flushSync();
}

it("loads page 1 when a failed first load is retried", async () => {
    show(null);
    let answer!: (r: Result) => void;
    fetchPage.mockReturnValueOnce(new Promise((resolve) => (answer = resolve)));
    expect(document.body.textContent).toContain(messages["profile-lists-load-failed"]);

    click();
    expect(fetchPage.mock.calls[0][2]).toBe(1);
    expect(button()?.disabled).toBe(true);
    expect(document.body.textContent).not.toContain("no public lists");

    answer(result(["one"]));
    await vi.waitFor(() => expect(names()).toEqual(["one"]));
    expect(button()).toBeNull();
});

it("appends the next page and retries the same page after a failure", async () => {
    vi.spyOn(console, "error").mockImplementation(() => {});
    show(result(["one"], 1, 2));
    fetchPage.mockRejectedValueOnce(new Error("offline")).mockResolvedValueOnce(result(["two"], 2, 2));

    click();
    await vi.waitFor(() => expect(document.body.textContent).toContain(messages["profile-lists-load-failed"]));
    click();
    await vi.waitFor(() => expect(names()).toEqual(["one", "two"]));
    expect(fetchPage.mock.calls.map((call) => call[2])).toEqual([2, 2]);
});

it("drops the loaded lists when the data is loaded again, as after signing out in another tab", async () => {
    const reload = show(result(["private"], 1, 2));
    fetchPage.mockResolvedValueOnce(result(["shared"], 2, 2));
    click();
    await vi.waitFor(() => expect(names()).toEqual(["private", "shared"]));

    reload(result(["public"]));
    expect(names()).toEqual(["public"]);
});

it("drops retried lists when the next load fails as well", async () => {
    const reload = show(null);
    fetchPage.mockResolvedValueOnce(result(["private"]));
    click();
    await vi.waitFor(() => expect(names()).toEqual(["private"]));

    reload(null);
    expect(names()).toEqual([]);
    expect(document.body.textContent).toContain(messages["profile-lists-load-failed"]);
});

it("ignores a page that was requested before the data was loaded again", async () => {
    const reload = show(result(["private"], 1, 2));
    let answer!: (r: Result) => void;
    fetchPage.mockReturnValueOnce(new Promise((resolve) => (answer = resolve)));
    click();

    reload(result(["public"]));
    answer(result(["shared"], 2, 2));
    await vi.waitFor(() => expect(button()).toBeNull());
    expect(names()).toEqual(["public"]);
});
