import { flushSync, mount, unmount } from "svelte";
import { addMessages, init, locale } from "svelte-i18n";
import { beforeAll, expect, it, vi } from "vitest";
import de from "#lib/i18n/locales/de.json";
import en from "#lib/i18n/locales/en.json";
import { translatePluginError } from "#lib/util/plugin_error_i18n.ts";
import PluginCard from "./plugin_card.svelte";

beforeAll(() => {
    addMessages("en", en);
    addMessages("de", de);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

it.each([
    { language: "en", messages: en, lastSyncAt: undefined },
    { language: "de", messages: de, lastSyncAt: "2026-10-03T12:00:00Z" },
])("displays the localized incomplete sync warning in $language", async ({ language, messages, lastSyncAt }) => {
    locale.set(language);
    const target = document.createElement("div");
    document.body.append(target);
    const card = mount(PluginCard, {
        target,
        props: {
            title: "Test plugin",
            active: true,
            onclick: vi.fn(),
            oninfo: vi.fn(),
            ontoggle: vi.fn(),
            lastSyncAt,
            error: translatePluginError("sync_incomplete", "internal diagnostic"),
        },
    });
    try {
        flushSync();
        expect(target.textContent).toContain(messages["plugin-error-sync-incomplete"]);
        expect(target.textContent).not.toContain("internal diagnostic");
        expect(Boolean(target.querySelector(".fa-clock"))).toBe(Boolean(lastSyncAt));
    } finally {
        await unmount(card);
        target.remove();
    }
});
