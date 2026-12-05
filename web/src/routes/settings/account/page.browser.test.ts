import { flushSync, mount, unmount } from "svelte";
import { addMessages, init, locale } from "svelte-i18n";
import { afterAll, afterEach, beforeAll, expect, it, vi } from "vitest";
import { defaultLocale } from "#lib/i18n/locales.ts";
import de from "#lib/i18n/locales/de.json";
import en from "#lib/i18n/locales/en.json";
import fr from "#lib/i18n/locales/fr.json";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import Page from "./+page.svelte";

vi.mock("$app/state", () => ({ page: { data: {} } }));
vi.mock("$app/navigation", () => ({ refreshAll: vi.fn() }));
vi.mock("$app/env/public", () => ({ PUBLIC_POCKETBASE_URL: "https://notice.example.invalid" }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));

const { showModal, close } = HTMLDialogElement.prototype;

beforeAll(() => {
    addMessages("en", en);
    addMessages("de", de);
    addMessages("fr", fr);
    init({ fallbackLocale: defaultLocale, initialLocale: defaultLocale });
    // jsdom does not implement native dialog methods yet.
    HTMLDialogElement.prototype.showModal ??= function () { this.open = true; };
    HTMLDialogElement.prototype.close ??= function () { this.open = false; };
});

afterAll(() => {
    HTMLDialogElement.prototype.showModal = showModal;
    HTMLDialogElement.prototype.close = close;
});

afterEach(() => {
    currentUser.set(null);
    vi.clearAllMocks();
    vi.restoreAllMocks();
    vi.unstubAllGlobals();
});

it.each([
    { language: "en", messages: en, notice: en["account-delete-photo-handover"] },
    { language: "de", messages: de, notice: de["account-delete-photo-handover"] },
    { language: "fr", messages: fr, notice: en["account-delete-photo-handover"] },
])("shows both warnings and only requests deletion on confirmation ($language)", async ({ language, messages, notice }) => {
    locale.set(language);
    vi.spyOn(window, "scrollTo").mockImplementation(() => {});
    const request = vi.fn(async () =>
        Response.json({ message: "Fixture rejects deletion." }, { status: 400 }),
    );
    vi.stubGlobal("fetch", request);
    const user = {
        id: "notice-test-user",
        collectionId: "users",
        collectionName: "users",
        email: "notice@example.invalid",
        password: "",
    };
    currentUser.set(user);

    const target = document.body.appendChild(document.createElement("div"));
    const component = mount(Page, {
        target,
        props: {
            data: {
                user,
                settings: {},
                notifications: undefined,
                origin: undefined,
                apiTokens: { items: [], page: 1, perPage: 30, totalItems: 0, totalPages: 0 },
            },
        },
    });

    try {
        flushSync();
        const open = target.querySelector<HTMLButtonElement>("#delete-account")!;
        open.click();
        const dialog = target.querySelector<HTMLDialogElement>("dialog[open]")!;
        const paragraphs = Array.from(dialog.querySelectorAll("p"), (p) => p.textContent?.trim());
        expect(paragraphs).toEqual([messages["account-delete-confirm"], notice]);
        expect(request).not.toHaveBeenCalled();

        const cancel = Array.from(dialog.querySelectorAll("button"))
            .find((button) => button.textContent?.trim() === messages.cancel)!;
        cancel.click();
        expect(dialog.open).toBe(false);
        expect(request).not.toHaveBeenCalled();

        open.click();
        dialog.querySelector<HTMLButtonElement>('button[name="delete"]')!.click();
        expect(dialog.open).toBe(false);
        expect(request).toHaveBeenCalledExactlyOnceWith("/api/v1/user/notice-test-user", { method: "DELETE" });
        await vi.waitFor(() => expect(show_toast).toHaveBeenCalledOnce());
    } finally {
        await unmount(component);
        target.remove();
    }
});
