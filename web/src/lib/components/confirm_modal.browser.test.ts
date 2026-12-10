import { flushSync, mount, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import ConfirmModal from "./confirm_modal.svelte";

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
});

function confirmButton(props: Record<string, unknown>) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(mount(ConfirmModal, { target, props: { text: "Sure?", id: "modal", ...props } }));
    flushSync();
    return target.querySelector<HTMLButtonElement>("#modal-confirm")!;
}

describe("ConfirmModal confirm button", () => {
    it("is destructive for the default delete action", () => {
        expect(confirmButton({}).className).toBe("btn-danger");
    });

    it("is neutral for any other action", () => {
        expect(confirmButton({ action: "block-user" }).className).toBe("btn-primary");
        expect(confirmButton({ action: "block-user", danger: false }).className).toBe("btn-primary");
    });

    it("is destructive for another action when asked", () => {
        expect(confirmButton({ action: "block-user", danger: true }).className).toBe("btn-danger");
    });
});
