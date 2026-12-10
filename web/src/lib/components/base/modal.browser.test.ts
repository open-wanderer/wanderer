import { flushSync, mount, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import ModalHarness, { type ModalHarnessApi } from "./modal_harness.svelte";

const mounted: ReturnType<typeof mount>[] = [];

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });

    // jsdom has neither dialog.showModal nor dialog.close.
    HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
        this.setAttribute("open", "");
    };
    HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
        this.removeAttribute("open");
        this.dispatchEvent(new Event("close"));
    };
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
});

function mountModal(props: Record<string, unknown> = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    const api = {} as ModalHarnessApi;
    mounted.push(mount(ModalHarness, { target, props: { api, ...props } }));
    flushSync();
    return { api, dialog: target.querySelector("dialog")! };
}

function titleOf(dialog: HTMLDialogElement) {
    const id = dialog.getAttribute("aria-labelledby");
    expect(id).toBeTruthy();
    return dialog.ownerDocument.getElementById(id!)!;
}

describe("Modal accessible name", () => {
    it("names the dialog by its title", () => {
        const { dialog } = mountModal({ title: "Report trail" });

        expect(titleOf(dialog).tagName).toBe("H3");
        expect(titleOf(dialog).textContent?.trim()).toBe("Report trail");
    });

    it("follows the title when the prop changes", () => {
        const { api, dialog } = mountModal({ title: "Report trail" });

        api.setTitle("Report sent");
        flushSync();

        expect(titleOf(dialog).textContent?.trim()).toBe("Report sent");
    });

    it("resolves each dialog to its own title when two share an id", () => {
        const first = mountModal({ id: "same", title: "First" });
        const second = mountModal({ id: "same", title: "Second" });

        expect(first.dialog.getAttribute("aria-labelledby")).not.toBe(
            second.dialog.getAttribute("aria-labelledby"),
        );
        expect(titleOf(first.dialog).textContent?.trim()).toBe("First");
        expect(titleOf(second.dialog).textContent?.trim()).toBe("Second");
    });
});

describe("Modal description", () => {
    it("sets aria-describedby from the describedby prop", () => {
        const { dialog } = mountModal({ describedby: "harness-description" });

        expect(dialog.getAttribute("aria-describedby")).toBe("harness-description");
    });

    it("has no aria-describedby without the prop", () => {
        const { dialog } = mountModal();

        expect(dialog.hasAttribute("aria-describedby")).toBe(false);
    });
});

describe("Modal focusTitle", () => {
    it("moves focus to the title, which is not in the tab order", () => {
        const { api, dialog } = mountModal();
        api.openModal();
        const title = titleOf(dialog);

        expect(title.getAttribute("tabindex")).toBe("-1");
        expect(document.activeElement).not.toBe(title);
        api.focusTitle();

        expect(document.activeElement).toBe(title);
    });
});

describe("Modal close button", () => {
    it("is labelled with the translated close text", () => {
        const { dialog } = mountModal();
        const button = dialog.querySelector<HTMLButtonElement>("button.btn-icon")!;

        expect(button.textContent?.trim()).toBe(messages.close);
    });

    it("fires onclose once for the button and once for a close by the browser", () => {
        const onclose = vi.fn();
        const { api, dialog } = mountModal({ onclose });
        api.openModal();

        dialog.querySelector<HTMLButtonElement>("button.btn-icon")!.click();
        expect(onclose).toHaveBeenCalledTimes(1);

        api.openModal();
        // The browser closes a modal dialog on Escape and fires the close event.
        dialog.close();
        expect(onclose).toHaveBeenCalledTimes(2);
    });
});

describe("Modal locked", () => {
    it("cancels Escape and disables the close button only while locked", () => {
        const { api, dialog } = mountModal({ locked: true });
        api.openModal();
        const button = dialog.querySelector<HTMLButtonElement>("button.btn-icon")!;

        const escape = new Event("cancel", { cancelable: true });
        dialog.dispatchEvent(escape);

        expect(escape.defaultPrevented).toBe(true);
        expect(button.disabled).toBe(true);

        api.setLocked(false);
        flushSync();
        const free = new Event("cancel", { cancelable: true });
        dialog.dispatchEvent(free);

        expect(free.defaultPrevented).toBe(false);
        expect(button.disabled).toBe(false);
    });
});
