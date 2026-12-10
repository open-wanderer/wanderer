import { flushSync, mount, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import Textarea from "./textarea.svelte";

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
});

function mountTextarea(props: Record<string, unknown> = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(Textarea, { target, props }));
    flushSync();
    return target.querySelector("textarea")!;
}

describe("Textarea", () => {
    it("renders without the optional attributes when none is given", () => {
        const textarea = mountTextarea({ name: "note" });

        for (const attribute of ["id", "maxlength", "required", "disabled", "aria-invalid", "aria-describedby"]) {
            expect(textarea.hasAttribute(attribute)).toBe(false);
        }
        expect(textarea.classList.contains("border-red-400")).toBe(false);
    });

    it("passes id, maxlength, required and disabled through", () => {
        const textarea = mountTextarea({ id: "field", maxlength: 1000, required: true, disabled: true });

        expect(textarea.id).toBe("field");
        expect(textarea.getAttribute("maxlength")).toBe("1000");
        expect(textarea.required).toBe(true);
        expect(textarea.disabled).toBe(true);
    });

    it("marks itself invalid with the error colors and no error line", () => {
        const textarea = mountTextarea({ invalid: true, describedby: "field-error" });

        expect(textarea.getAttribute("aria-invalid")).toBe("true");
        expect(textarea.getAttribute("aria-describedby")).toBe("field-error");
        expect(textarea.classList.contains("border-red-400")).toBe(true);
        expect(textarea.classList.contains("bg-input-background-error")).toBe(true);
        expect(document.querySelector(".textfield-error")).toBeNull();
    });

    it("keeps the error line and colors of the error prop", () => {
        const textarea = mountTextarea({ error: "Too short" });

        expect(textarea.classList.contains("border-red-400")).toBe(true);
        expect(document.querySelector(".textfield-error")?.textContent?.trim()).toBe("Too short");
    });
});
