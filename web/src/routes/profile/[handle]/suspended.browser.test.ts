import { createRawSnippet, flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Block } from "#lib/models/block.ts";
import Layout from "./+layout.svelte";

const pageState = vi.hoisted(() => ({
    params: { handle: "@demo@wanderer.test" },
    data: {},
    url: new URL("https://wanderer.test/profile/@demo@wanderer.test"),
}));

vi.mock("$app/state", () => ({ page: pageState }));
vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
    afterNavigate: vi.fn(),
}));
vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "http://backend.example",
    PUBLIC_PRIVATE_INSTANCE: undefined,
    PUBLIC_DISABLE_SIGNUP: undefined,
    PUBLIC_MAP_MAX_POLYLINES: undefined,
}));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
// The menu and the share dialog mount these although the tests never open them.
vi.mock("#lib/components/profile/profile_share_modal.svelte", () => ({ default: () => {} }));

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    document.head.replaceChildren();
});

const children = createRawSnippet(() => ({
    render: () => `<div data-testid="child-page">Child page</div>`,
}));

const suspendedProfile = {
    id: "aaaaaaaaaaaaaaa",
    username: "demo",
    preferredUsername: "demo",
    acct: "@demo@wanderer.test",
    bio: "",
    icon: "",
    followers: 0,
    following: 0,
    createdAt: "",
    uri: "https://wanderer.test/api/v1/activitypub/user/demo",
    suspended: true,
};

const activeProfile = {
    ...suspendedProfile,
    username: "Demo Name",
    bio: "I walk a lot",
    icon: "https://wanderer.test/face.jpg",
    followers: 3,
    following: 4,
    createdAt: "2025-05-05T15:07:59.943Z",
    suspended: undefined,
};

function mountLayout(profile: Record<string, unknown>, extra: Record<string, unknown> = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    const data = {
        profile,
        actor: { id: profile.id, is_local: true, actor_type: "person" },
        isOwnProfile: false,
        follow: null,
        block: null,
        user: null,
        ...extra,
    };
    mounted.push(mount(Layout, { target, props: { data, children } as never }));
    flushSync();
    return target;
}

const meta = (selector: string) => document.head.querySelector(selector);

describe("profile layout of a suspended account", () => {
    it("renders the title, the sentence and the handle of the address, and nothing else", async () => {
        const target = mountLayout(suspendedProfile);
        await tick();

        const section = target.querySelector("section")!;
        expect(section.querySelector("h2")?.textContent?.trim()).toBe("This account is suspended");
        expect(section.textContent).toContain("Its profile, trails and lists are not available.");
        expect(section.textContent).toContain("@demo@wanderer.test");
        expect(section.getAttribute("aria-labelledby")).toBe(section.querySelector("h2")!.id);
        expect(target.querySelector("[data-testid=child-page]")).toBeNull();
        for (const selector of ["img", "a", "button", "[role=menu]", "[role=menuitem]", "nav", "hr", "h4"]) {
            expect(target.querySelector(selector), selector).toBeNull();
        }
        expect(target.textContent).not.toMatch(/Joined|Followers|Following|Share profile/i);
    });

    it("takes the handle from the route parameter, not from the profile data", () => {
        pageState.params = { handle: "@other@remote.example" };
        try {
            const target = mountLayout({ ...suspendedProfile, username: "Real Name", acct: "@real@wanderer.test" });

            expect(target.textContent).toContain("@other@remote.example");
            expect(target.textContent).not.toContain("Real Name");
            expect(target.textContent).not.toContain("@real@wanderer.test");
        } finally {
            pageState.params = { handle: "@demo@wanderer.test" };
        }
    });

    it("has a generic head without description, image or profile type", () => {
        mountLayout({ ...suspendedProfile, bio: "should never show", icon: "https://wanderer.test/face.jpg" });

        expect(document.title).toBe("This account is suspended | wanderer");
        expect(meta("meta[name=description]")).toBeNull();
        expect(meta("meta[property='og:description']")).toBeNull();
        expect(meta("meta[property='og:image']")).toBeNull();
        expect(meta("meta[property='og:type']")).toBeNull();
        expect(meta("meta[property='profile:username']")).toBeNull();
        expect(document.head.innerHTML).not.toContain("should never show");
        expect(document.head.innerHTML).not.toContain("face.jpg");
    });

    it("looks the same for a viewer who blocked the account", () => {
        const block = { id: "bbbbbbbbbbbbbbb", blocker: "vvvvvvvvvvvvvvv", blocked: suspendedProfile.id } as Block;
        const target = mountLayout(suspendedProfile, { block, user: { id: "uuuuuuuuuuuuuuu" } });

        expect(target.querySelector("section h2")?.textContent?.trim()).toBe("This account is suspended");
        expect(target.querySelector("[data-testid=child-page]")).toBeNull();
        expect(target.querySelector("button")).toBeNull();
        expect(document.title).toBe("This account is suspended | wanderer");
    });
});

describe("profile layout of an active account", () => {
    it("renders the profile and its page as before", () => {
        const target = mountLayout(activeProfile);

        expect(target.querySelector("[data-testid=child-page]")).not.toBeNull();
        expect(target.querySelector("#profile-name-heading")?.textContent?.trim()).toBe("Demo Name");
        expect(target.querySelector("img")?.getAttribute("src")).toBe("https://wanderer.test/face.jpg");
        expect(target.querySelector("[data-suspended-notice]")).toBeNull();
        expect(document.title).toBe("Profile | wanderer");
        expect(meta("meta[property='og:type']")?.getAttribute("content")).toBe("profile");
    });
});
