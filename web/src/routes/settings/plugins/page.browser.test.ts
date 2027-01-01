import { flushSync, mount, unmount } from "svelte";
import { addMessages, init, locale } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, expect, it, vi } from "vitest";
import de from "#lib/i18n/locales/de.json";
import en from "#lib/i18n/locales/en.json";
import type { PluginInstance } from "#lib/models/plugin_instance.ts";
import type { PluginProvider } from "#lib/models/plugin_provider.ts";
import type { User } from "#lib/models/user.ts";
import { pluginInstances } from "#lib/stores/plugin_instance_store.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import Page from "./+page.svelte";

vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "https://a.example",
    PUBLIC_MAP_MAX_POLYLINES: undefined,
    PUBLIC_PRIVATE_INSTANCE: undefined,
}));
vi.mock("#lib/stores/theme_store.ts", async () => {
    const { writable } = await import("svelte/store");
    return { theme: writable("light") };
});
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));

const rawDiagnostic = "private provider diagnostic";
const warning = en["plugin-error-sync-incomplete"];
const remapPreview = "/api/v1/plugin-system/category-remap/preview";
const provider: PluginProvider = {
    id: "test-plugin",
    type: "trails",
    name: "Test plugin",
    auth: { type: "oauth2" },
    capabilities: ["list_activities.v1"],
    status: "available",
};
const incomplete: PluginInstance = {
    id: "test-instance",
    user: "owner",
    plugin_id: provider.id,
    enabled: true,
    status: "configured",
    last_error: diagnostic("sync_incomplete"),
};
const mounted: ReturnType<typeof mount>[] = [];

function diagnostic(code: string) {
    return { code, message: rawDiagnostic };
}

function renderPage(instance: PluginInstance, plugin = provider) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(Page, {
        target,
        props: {
            data: {
                instance: {}, dismissedAnnouncement: undefined, notifications: undefined,
                settings: {},
                user: null,
                origin: "https://a.example",
                pluginProviders: [plugin],
                pluginInstances: [instance],
                categories: [],
                subcategories: [],
            },
        },
    }));
    flushSync();
    expect(target.textContent).toContain(plugin.name);
    expect(target.textContent).not.toContain(rawDiagnostic);
    return target;
}

beforeAll(() => {
    addMessages("en", en);
    addMessages("de", de);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

beforeEach(() => {
    currentUser.set({ id: incomplete.user } as User);
    locale.set("en");
    vi.stubGlobal("fetch", vi.fn(async (url: RequestInfo | URL) => {
        if (url === remapPreview) return Response.json({ count: 0 });
        throw new Error(`Unexpected plugin request: ${url}`);
    }));
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    pluginInstances.set([]);
    currentUser.set(null);
    document.body.replaceChildren();
    vi.unstubAllGlobals();
    vi.useRealTimers();
});

it.each([
    { language: "en", messages: en },
    { language: "de", messages: de },
])("distinguishes OAuth reconnect from a password error in $language", ({ language, messages }) => {
    locale.set(language);
    const instance: PluginInstance = {
        ...incomplete,
        status: "needs_reauth",
        last_error: diagnostic("auth_failed"),
    };
    const oauthCard = renderPage(instance);
    const sessionCard = renderPage(instance, { ...provider, auth: { type: "session" } });
    expect(oauthCard.textContent).toContain(messages["plugin-error-reconnect-required"]);
    expect(oauthCard.textContent).not.toContain(messages["wrong-username-or-password"]);
    expect(sessionCard.textContent).toContain(messages["wrong-username-or-password"]);
    expect(sessionCard.textContent).not.toContain(messages["plugin-error-reconnect-required"]);
});

it("prioritizes the plugin setup error over the instance's OAuth error", () => {
    const card = renderPage(
        { ...incomplete, status: "needs_reauth", last_error: diagnostic("auth_failed") },
        { ...provider, status: "error", error: rawDiagnostic },
    );
    expect(card.textContent).toContain(en["plugin-setup-error"]);
    expect(card.textContent).not.toContain(en["plugin-error-reconnect-required"]);
    expect(card.textContent).not.toContain(en["wrong-username-or-password"]);
});

it.each([
    { state: "disabled", fields: { enabled: false } },
    { state: "busy", fields: { busy: true } },
    { state: "syncing", fields: { status: "syncing" } },
] as const)("hides the previous incomplete sync warning while $state", ({ fields }) => {
    const card = renderPage({ ...incomplete, ...fields });
    expect(card.textContent).not.toContain(warning);
    expect(card.textContent).not.toContain(en["plugin-setup-error"]);
    expect(card.querySelector(".fa-triangle-exclamation")).toBeNull();
});

it.each([
    { code: "invalid_grant", fields: { enabled: false, status: "needs_reauth" }, key: "plugin-error-reconnect-required" },
    { code: "sync_timeout", fields: { busy: true }, key: "plugin-error-sync-timeout" },
    { code: "unknown", fields: {}, key: "plugin-setup-error" },
] as const)("keeps the localized $code diagnostic on the card", ({ code, fields, key }) => {
    const card = renderPage({ ...incomplete, ...fields, last_error: diagnostic(code) });
    expect(card.textContent).toContain(en[key]);
});

it("hides the warning during a new sync, restores it after polling, and hides it on toggle-off", async () => {
    vi.useFakeTimers({ toFake: ["setInterval", "clearInterval"] });
    vi.mocked(fetch).mockImplementation(async (url) => {
        if (url === remapPreview) return Response.json({ count: 0 });
        if (url === "/api/v1/plugin-system/sync") return Response.json({ started: true });
        if (url === "/api/v1/plugin-instance?perPage=-1") return Response.json({ items: [incomplete] });
        if (url === `/api/v1/plugin-instance/${incomplete.id}`) {
            return Response.json({ ...incomplete, enabled: false });
        }
        throw new Error(`Unexpected plugin request: ${url}`);
    });

    const card = renderPage(incomplete);
    const toggle = card.querySelector<HTMLInputElement>('input[type="checkbox"]')!;
    const getSyncButton = () =>
        card.querySelector<HTMLButtonElement>(`button[aria-label="${en["plugin-sync-now"]}"]`);
    expect(card.textContent).toContain(warning);
    expect(toggle.checked).toBe(true);
    expect(toggle.disabled).toBe(false);
    expect(getSyncButton()?.disabled).toBe(false);

    getSyncButton()!.click();
    await vi.waitFor(() => expect(getSyncButton()?.disabled).toBe(true));
    expect(card.textContent).not.toContain(warning);

    await vi.advanceTimersByTimeAsync(3000);
    await vi.waitFor(() => expect(getSyncButton()?.disabled).toBe(false));
    expect(card.textContent).toContain(warning);
    expect(card.textContent).not.toContain(rawDiagnostic);

    toggle.click();
    await vi.waitFor(() => expect(getSyncButton()).toBeNull());
    const toggleRequest = vi.mocked(fetch).mock.calls.find(([url]) => url === `/api/v1/plugin-instance/${incomplete.id}`);
    expect(JSON.parse(String(toggleRequest?.[1]?.body))).toEqual({
        id: incomplete.id, enabled: false, status: "configured",
    });
    expect(toggle.checked).toBe(false);
    expect(card.textContent).not.toContain(warning);
});

it("keeps a queued sync busy and polling after ignoring the category remap", async () => {
    vi.useFakeTimers({ toFake: ["setInterval", "clearInterval"] });
    const dialogPrototype = HTMLDialogElement.prototype;
    const { showModal, close } = dialogPrototype;
    dialogPrototype.showModal = function () { this.open = true; };
    dialogPrototype.close = function () { this.open = false; };
    vi.stubGlobal("scrollTo", vi.fn());

    const updateUrl = `/api/v1/plugin-instance/${incomplete.id}`;
    let saved = {
        ...incomplete,
        config: { host: { categoryMapping: { hiking: { category: "test-category" } } } },
    };
    let polls = 0;
    vi.mocked(fetch).mockImplementation(async (url, options) => {
        if (url === remapPreview) return Response.json({ count: 1, backfilledSinceMapping: 1 });
        if (url === updateUrl && options?.method !== "POST") return Response.json(saved);
        if (url === updateUrl) {
            const { config } = JSON.parse(String(options?.body));
            saved = { ...saved, config };
            return Response.json(saved); // Update response is still configured and has no busy flag.
        }
        if (url === "/api/v1/plugin-instance?perPage=-1") {
            const instance = ++polls === 1
                ? { ...saved, busy: true }
                : { ...saved, busy: false, last_error: {}, last_sync_at: "2026-01-02T00:00:00Z" };
            return Response.json({ items: [instance] });
        }
        throw new Error(`Unexpected plugin request: ${url}`);
    });

    try {
        const card = renderPage({ ...saved, busy: true });
        const getDialog = () => card.querySelector<HTMLDialogElement>("dialog#plugin-category-remap-confirm");
        const getSyncButton = () =>
            card.querySelector<HTMLButtonElement>(`button[aria-label="${en["plugin-sync-now"]}"]`);
        await vi.waitFor(() => expect(getDialog()?.open).toBe(true));
        expect(getSyncButton()?.disabled).toBe(true);
        expect(card.textContent).not.toContain(warning);

        const ignore = [...getDialog()!.querySelectorAll("button")].find(
            (button) => button.textContent?.trim() === en["plugin-category-remap-ignore"],
        );
        expect(ignore).toBeDefined();
        ignore!.click();
        await vi.waitFor(() => expect(getDialog()).toBeNull());
        await vi.waitFor(() => expect(fetch).toHaveBeenCalledWith(updateUrl, expect.objectContaining({
            method: "POST",
            body: expect.stringContaining('"categoryRemapDismissedAt":'),
        })));
        expect(getSyncButton()?.disabled).toBe(true);
        expect(card.textContent).not.toContain(warning);

        await vi.advanceTimersByTimeAsync(3000);
        expect(polls).toBe(1);
        expect(getSyncButton()?.disabled).toBe(true);
        expect(card.textContent).not.toContain(warning);

        await vi.advanceTimersByTimeAsync(3000);
        expect(polls).toBe(2);
        expect(getSyncButton()?.disabled).toBe(false);
        expect(card.textContent).not.toContain(warning);
        expect(card.querySelector(`[title^="${en["last-sync"]}:"]`)).not.toBeNull();
    } finally {
        dialogPrototype.showModal = showModal;
        dialogPrototype.close = close;
    }
});

it.each([
    { old: true, remote: false, action: "ignore" },
    { old: undefined, remote: true, action: "escape" },
    { old: true, remote: false, action: "failed read" },
    { old: true, remote: false, action: "changed mapping" },
    { old: true, remote: false, action: "mismatched record" },
])("keeps the server waypoint choice on a stale category dismissal ($action)", async ({ old, remote, action }) => {
    const proto = HTMLDialogElement.prototype;
    const { showModal, close } = proto;
    proto.showModal = function () { this.open = true; };
    proto.close = function () { this.open = false; };
    vi.stubGlobal("scrollTo", vi.fn());
    const mapping = { hiking: { category: "test-category" } };
    const initial = { ...incomplete, config: { host: {
        sendWaypoints: old, categoryMapping: mapping, categoryMappingUpdatedAt: "2026-01-02T00:00:00Z",
    } } };
    const fresh = {
        ...initial,
        user: action === "mismatched record" ? "other-user" : initial.user,
        config: { plugin: { custom: "updated" }, host: {
            sendWaypoints: remote, categoryMapping: mapping, privacy: "settings",
            categoryMappingUpdatedAt: action === "changed mapping" ? "2026-01-03T00:00:00Z" : initial.config.host.categoryMappingUpdatedAt,
        } },
    };
    const url = `/api/v1/plugin-instance/${initial.id}`;
    const writes: Record<string, any>[] = [];
    const saved = vi.fn();
    vi.mocked(fetch).mockImplementation(async (input, options) => {
        if (input === remapPreview) return Response.json({ count: 1, backfilledSinceMapping: 1 });
        if (input === url && options?.cache === "no-store") {
            return action === "failed read" ? new Response(null, { status: 503 }) : Response.json(fresh);
        }
        if (input === url && options?.method === "POST") {
            const write = JSON.parse(String(options.body));
            writes.push(write);
            saved();
            return Response.json({ ...fresh, config: write.config, status: "needs_reauth" });
        }
        throw new Error(`Unexpected plugin request: ${input}`);
    });
    try {
        const card = renderPage(initial);
        const getDialog = () => card.querySelector<HTMLDialogElement>("dialog#plugin-category-remap-confirm");
        await vi.waitFor(() => expect(getDialog()?.open).toBe(true));
        if (action === "escape") {
            getDialog()!.open = false;
            getDialog()!.dispatchEvent(new Event("close"));
        } else {
            [...getDialog()!.querySelectorAll("button")].find(
                (button) => button.textContent?.trim() === en["plugin-category-remap-ignore"],
            )!.click();
        }
        await vi.waitFor(() => expect(fetch).toHaveBeenCalledWith(url, { cache: "no-store" }));
        await vi.waitFor(() => expect(getDialog()).toBeNull());
        if (action === "ignore" || action === "escape") {
            await vi.waitFor(() => expect(saved).toHaveBeenCalledOnce());
            expect(writes).toEqual([{ id: initial.id, config: {
                ...fresh.config, host: { ...fresh.config.host, categoryRemapDismissedAt: expect.any(String) },
            } }]);
            await vi.waitFor(() => expect(card.querySelector<HTMLInputElement>(".plugin-card-toggle input")?.disabled).toBe(true));
        } else {
            const { show_toast } = await import("#lib/stores/toast_store.svelte.ts");
            if (action !== "changed mapping") {
                await vi.waitFor(() => expect(show_toast).toHaveBeenCalledWith(expect.objectContaining({
                    text: en["plugin-category-remap-dismiss-error"],
                })));
            }
            // Let the mocked response body and dismissal continuation settle.
            await new Promise((resolve) => setTimeout(resolve, 0));
            expect(writes).toEqual([]);
        }
    } finally {
        proto.showModal = showModal;
        proto.close = close;
    }
});
