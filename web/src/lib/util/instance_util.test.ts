import { describe, expect, it } from "vitest";
import { announcementId, instanceText } from "./instance_util.ts";

describe("instanceText", () => {
    const instance = {
        headline: "Hello",
        intro: " ",
        translations: { de: { headline: "Hallo" }, fr: { headline: "" } },
    };

    it("uses the base language and falls back to the untranslated text", () => {
        expect(instanceText(instance, "headline", "de-CH")).toBe("Hallo");
        expect(instanceText(instance, "headline", "fr")).toBe("Hello");
        expect(instanceText(instance, "headline", null)).toBe("Hello");
    });

    it("treats blank, missing and malformed texts as unset", () => {
        expect(instanceText(instance, "intro", "de")).toBe("");
        expect(instanceText(undefined, "intro", "de")).toBe("");
        const malformed = { translations: { de: { intro: 3 } } } as any;
        expect(instanceText(malformed, "intro", "de")).toBe("");
        expect(instanceText({ translations: null }, "intro", "de")).toBe("");
    });
});

describe("announcementId", () => {
    it("changes with the announcement but not with other settings", () => {
        const id = announcementId({ announcement: "Maintenance" });
        expect(announcementId({ announcement: "Maintenance", name: "Club" })).toBe(id);
        expect(announcementId({ announcement: "Back online" })).not.toBe(id);
        expect(
            announcementId({
                announcement: "Maintenance",
                translations: { de: { announcement: "Wartung" } },
            }),
        ).not.toBe(id);
    });
});
