import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { login } from "#lib/stores/user_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import Page from "./+page.svelte";

const pageState = vi.hoisted(() => ({
    url: new URL("https://wanderer.test/login"),
    data: {} as Record<string, unknown>,
}));

vi.mock("$app/state", () => ({ page: pageState }));
vi.mock("$app/env/public", () => ({ PUBLIC_DISABLE_SIGNUP: undefined }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/user_store.ts", () => ({ login: vi.fn() }));
vi.mock("#lib/stores/theme_store.ts", async () => {
    const { writable } = await import("svelte/store");
    return { theme: writable("light") };
});

const authMethods = {
    password: { enabled: true },
    usernamePassword: true,
    emailPassword: false,
    oauth2: { providers: [] },
};

const refusal = {
    status: 403,
    message: "This account is suspended.",
    data: { account: { code: "account_suspended", message: "This account is suspended." } },
};

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.clearAllMocks();
});

function mountPage(search = "") {
    pageState.url = new URL(`https://wanderer.test/login${search}`);
    pageState.data = { authMethods };
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(Page, { target, props: { data: { authMethods } } as never }));
    flushSync();
    return target;
}

async function submit(target: HTMLElement) {
    const username = target.querySelector<HTMLInputElement>("input[name=username]")!;
    const password = target.querySelector<HTMLInputElement>("input[name=password]")!;
    for (const [input, value] of [[username, "alice"], [password, "correct horse"]] as const) {
        input.value = value;
        input.dispatchEvent(new Event("input", { bubbles: true }));
    }
    const button = target.querySelector<HTMLButtonElement>("button[type=submit]")!;
    button.focus();
    target.querySelector("form")!.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }));
    return button;
}

async function settle() {
    for (let i = 0; i < 5; i++) {
        await tick();
        await new Promise((resolve) => setTimeout(resolve, 0));
    }
}

const notice = (target: HTMLElement) => target.querySelector<HTMLElement>("[data-suspended-notice]");

describe("login page, suspended notice", () => {
    it("shows the notice with its title focused when the address says so", () => {
        const target = mountPage("?suspended=1");

        const element = notice(target)!;
        expect(element).not.toBeNull();
        const title = element.querySelector("h2")!;
        expect(title.textContent?.trim()).toBe("This account is suspended");
        expect(element.querySelector("p")?.textContent?.trim()).toBe(
            "You can't sign in while the suspension lasts. If you think this is a mistake, contact the admins of this server.",
        );
        expect(document.activeElement).toBe(title);
        expect(element.closest("[role=alert]")).not.toBeNull();
    });

    it("has the notice container in place, empty, before anything is refused", () => {
        const target = mountPage();

        expect(notice(target)).toBeNull();
        const region = target.querySelector("[role=alert]")!;
        expect(region.textContent?.trim()).toBe("");
    });

    it("shows the notice for the coded 403 without a toast and leaves the focus on the button", async () => {
        // A browser takes the focus from the button while it is disabled for the request.
        vi.mocked(login).mockImplementation(async () => {
            (document.activeElement as HTMLElement).blur();
            throw new APIError(403, refusal.message, refusal);
        });
        const target = mountPage();

        const button = await submit(target);
        await settle();

        expect(notice(target)).not.toBeNull();
        expect(show_toast).not.toHaveBeenCalled();
        expect(document.activeElement).toBe(button);
    });

    it("removes the notice when the next attempt starts", async () => {
        const target = mountPage("?suspended=1");
        vi.mocked(login).mockReturnValue(new Promise<void>(() => {}));

        await submit(target);
        await settle();

        expect(login).toHaveBeenCalledOnce();
        expect(notice(target)).toBeNull();
    });

    it("shows today's toast and no notice for wrong credentials", async () => {
        vi.mocked(login).mockRejectedValue(new APIError(400, "Failed to authenticate.", { status: 400, message: "Failed to authenticate.", data: {} }));
        const target = mountPage();

        await submit(target);
        await settle();

        expect(notice(target)).toBeNull();
        expect(show_toast).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ type: "error", text: "Wrong username or password" }));
    });

    it("shows the usual error for another 403", async () => {
        vi.mocked(login).mockRejectedValue(new APIError(403, "Forbidden", { status: 403, message: "Forbidden", data: {} }));
        const target = mountPage();

        await submit(target);
        await settle();

        expect(notice(target)).toBeNull();
        expect(show_toast).toHaveBeenCalledOnce();
    });

    it("lets long words wrap inside the width of the panel", () => {
        const target = mountPage("?suspended=1");

        const region = target.querySelector<HTMLElement>("[role=alert]")!;
        const element = notice(target)!;
        expect(region.className).toContain("max-w-full");
        // The panel may shrink below the width of its fields, and the fields follow it.
        expect(target.querySelector("form")!.className).toContain("min-w-0");
        for (const fields of target.querySelectorAll<HTMLElement>("form .w-80")) {
            expect(fields.className).toContain("max-w-full");
        }
        expect(element.querySelector("h2")!.className).toContain("break-words");
        expect(element.querySelector("p")!.className).toContain("break-words");
        expect(element.querySelector("div")!.className).toContain("min-w-0");
    });
});
