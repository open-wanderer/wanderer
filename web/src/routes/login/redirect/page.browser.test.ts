import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { oauth_login } from "#lib/stores/user_store.ts";
import { APIError } from "#lib/util/api_util.ts";
import Page from "./+page.svelte";

const pageState = vi.hoisted(() => ({ url: new URL("https://wanderer.test/login/redirect") }));

vi.mock("$app/state", () => ({ page: pageState }));
vi.mock("$app/navigation", () => ({ goto: vi.fn() }));
vi.mock("#lib/stores/user_store.ts", () => ({ oauth_login: vi.fn() }));

const refusal = {
    status: 403,
    message: "This account is suspended.",
    data: { account: { code: "account_suspended", message: "This account is suspended." } },
};

const mounted: ReturnType<typeof mount>[] = [];
const replace = vi.fn();

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

beforeEach(() => {
    localStorage.setItem("provider", JSON.stringify({ name: "oidc", state: "s1", codeVerifier: "v" }));
    vi.stubGlobal("location", { replace, href: "https://wanderer.test/login/redirect" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    localStorage.clear();
    vi.unstubAllGlobals();
    vi.clearAllMocks();
});

async function mountCallback() {
    pageState.url = new URL("https://wanderer.test/login/redirect?state=s1&code=c1");
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(Page, { target, props: { data: { appLogin: null, appLoginRefused: false } } as never }));
    flushSync();
    for (let i = 0; i < 3; i++) {
        await tick();
        await new Promise((resolve) => setTimeout(resolve, 0));
    }
    return target;
}

describe("OAuth callback page", () => {
    it("goes to the login page when the backend refuses the account as suspended", async () => {
        vi.mocked(oauth_login).mockRejectedValue(new APIError(403, refusal.message, refusal));

        const target = await mountCallback();

        expect(replace).toHaveBeenCalledExactlyOnceWith("/login?suspended=1");
        expect(target.textContent).not.toContain("oauth_error");
    });

    it("shows its usual error for any other failure", async () => {
        vi.mocked(oauth_login).mockRejectedValue(new APIError(403, "Forbidden", { status: 403, message: "Forbidden", data: {} }));

        const target = await mountCallback();

        expect(replace).not.toHaveBeenCalled();
        expect(target.textContent).toContain("oauth_error");
    });

    it("goes to the start page after a successful login", async () => {
        vi.mocked(oauth_login).mockResolvedValue(undefined);

        await mountCallback();

        expect(replace).toHaveBeenCalledExactlyOnceWith("/");
    });
});
