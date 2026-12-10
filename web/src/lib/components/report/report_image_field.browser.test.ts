import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import Harness, { type ImageFieldProbe } from "./report_image_field_harness.svelte";

const convert = vi.hoisted(() => vi.fn());
vi.mock("heic2any", () => ({ default: convert }));

const mounted: ReturnType<typeof mount>[] = [];
const created = new Map<string, File>();
const revoked: string[] = [];
let counter = 0;

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

beforeEach(() => {
    convert.mockReset();
    URL.createObjectURL = vi.fn((blob: Blob) => {
        const url = `blob:test/${++counter}`;
        created.set(url, blob as File);
        return url;
    });
    URL.revokeObjectURL = vi.fn((url: string) => {
        revoked.push(url);
    });
});

afterEach(async () => {
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    created.clear();
    revoked.length = 0;
});

async function settle() {
    for (let i = 0; i < 6; i++) await tick();
}

function image(name: string, type: string, size = 10) {
    return new File([new Uint8Array(size)], name, { type });
}

function mountField(props: { error?: string; disabled?: boolean } = {}) {
    const state = { file: null, converting: false, focus: () => {} } as ImageFieldProbe;
    const target = document.createElement("div");
    document.body.append(target);
    const component = mount(Harness, { target, props: { probe: state, ...props } });
    mounted.push(component);
    flushSync();
    return { target, state, component };
}

const nativeInput = (target: HTMLElement) => target.querySelector<HTMLInputElement>("input[type=file]")!;
const addButton = (target: HTMLElement) =>
    [...target.querySelectorAll<HTMLButtonElement>("button")].find((b) => b.textContent?.includes("Add image"));
const removeButton = (target: HTMLElement) =>
    [...target.querySelectorAll<HTMLButtonElement>("button")].find((b) => b.textContent?.includes("Remove image"));

async function choose(target: HTMLElement, file: File) {
    const input = nativeInput(target);
    Object.defineProperty(input, "files", { configurable: true, value: [file] });
    input.dispatchEvent(new Event("change", { bubbles: true }));
    await settle();
}

describe("report image field", () => {
    it("offers Add image with a hint that describes the button, and accepts the five types", () => {
        const { target, state } = mountField();
        const button = addButton(target)!;

        expect(button.disabled).toBe(false);
        expect(target.textContent).toContain("Optional. JPEG, PNG or WebP, up to 10 MB.");
        const hint = document.getElementById(button.getAttribute("aria-describedby")!)!;
        expect(hint.textContent).toContain("Optional. JPEG, PNG or WebP, up to 10 MB.");
        expect(nativeInput(target).accept.split(",").sort()).toEqual(
            ["image/heic", "image/heif", "image/jpeg", "image/png", "image/webp"],
        );
        expect(nativeInput(target).tabIndex).toBe(-1);
        expect(state.file).toBeNull();
    });

    it("opens the native input from the visible button", () => {
        const { target } = mountField();
        const click = vi.spyOn(nativeInput(target), "click");

        addButton(target)!.click();

        expect(click).toHaveBeenCalledTimes(1);
    });

    it("shows the selected image with an empty alt, its name and a named Remove image", async () => {
        const { target, state } = mountField();
        await choose(target, image("trail photo.png", "image/png"));

        expect(state.file?.name).toBe("trail photo.png");
        const thumbnail = target.querySelector("img")!;
        expect(thumbnail.getAttribute("alt")).toBe("");
        expect(thumbnail.getAttribute("src")).toMatch(/^blob:test\//);
        expect(target.textContent).toContain("trail photo.png");
        expect(removeButton(target)!.getAttribute("aria-label")).toBe("Remove image trail photo.png");
        expect(removeButton(target)!.textContent?.trim()).toBe("Remove image");
        expect(addButton(target)).toBeUndefined();
        expect(target.textContent).not.toContain("Optional.");
        expect(document.activeElement).toBe(removeButton(target));
    });

    it("lets a long file name wrap without widening the dialog", async () => {
        const { target } = mountField();
        await choose(target, image(`${"long".repeat(40)}.png`, "image/png"));

        const name = [...target.querySelectorAll("span")].find((s) => s.textContent?.includes("longlong"))!;
        expect(name.className).toContain("break-all");
        expect(name.className).toContain("line-clamp-2");
        expect(name.className).toContain("min-w-0");
    });

    it("removes the image, revokes the preview, clears the native input and focuses Add image", async () => {
        const { target, state } = mountField();
        await choose(target, image("a.png", "image/png"));
        const url = target.querySelector("img")!.getAttribute("src")!;
        const input = nativeInput(target);
        const clear = vi.fn();
        Object.defineProperty(input, "value", { configurable: true, get: () => "", set: clear });

        removeButton(target)!.click();
        await settle();

        expect(state.file).toBeNull();
        expect(revoked).toContain(url);
        expect(clear).toHaveBeenCalledWith("");
        expect(target.querySelector("img")).toBeNull();
        expect(document.activeElement).toBe(addButton(target));
        expect(target.textContent).toContain("Optional.");
    });

    it("clears the native input after every pick so the same file can be chosen again", async () => {
        const { target } = mountField();
        const input = nativeInput(target);
        const clear = vi.fn();
        Object.defineProperty(input, "value", { configurable: true, get: () => "", set: clear });

        await choose(target, image("a.png", "image/png"));

        expect(clear).toHaveBeenCalledWith("");
    });

    it("refuses a wrong type with its message, keeps no file and leaves focus on Add image", async () => {
        const { target, state } = mountField();
        addButton(target)!.focus();
        await choose(target, image("a.gif", "image/gif"));

        expect(state.file).toBeNull();
        expect(target.textContent).toContain("This image format is not supported. Use JPEG, PNG or WebP.");
        expect(document.activeElement).toBe(addButton(target));
        expect(created.size).toBe(0);
    });

    it("refuses a file above 10 MB and offers the choice again", async () => {
        const { target, state } = mountField();
        await choose(target, image("big.png", "image/png", 10 * 1024 * 1024 + 1));

        expect(state.file).toBeNull();
        expect(target.textContent).toContain("The image is larger than 10 MB. Choose a smaller one.");
        expect(document.activeElement).toBe(addButton(target));

        await choose(target, image("ok.png", "image/png"));
        expect(state.file?.name).toBe("ok.png");
        expect(target.textContent).not.toContain("larger than 10 MB");
    });

    it("converts a HEIC photo while the button is disabled and the status says so", async () => {
        let finish!: (blob: Blob) => void;
        convert.mockReturnValue(new Promise((resolve) => (finish = resolve)));
        const { target, state } = mountField();

        await choose(target, image("IMG_1.heic", "image/heic"));

        expect(state.converting).toBe(true);
        expect(addButton(target)!.disabled).toBe(true);
        expect(target.querySelector("[role=status]")!.textContent).toContain("Converting image");
        expect(target.querySelector("[role=group]")!.getAttribute("aria-busy")).toBe("true");
        expect(target.textContent).not.toContain("Optional.");

        finish(new Blob(["jpeg"], { type: "image/jpeg" }));
        await settle();

        expect(state.converting).toBe(false);
        expect(state.file?.name).toBe("IMG_1.jpg");
        expect(state.file?.type).toBe("image/jpeg");
        expect(target.querySelector("[role=group]")!.getAttribute("aria-busy")).toBe("false");
    });

    it("treats a failed conversion as a wrong type and keeps nothing", async () => {
        convert.mockRejectedValue(new Error("broken"));
        const { target, state } = mountField();
        await choose(target, image("IMG_1.heic", "image/heic"));
        await vi.waitFor(() => expect(state.converting).toBe(false));

        expect(state.file).toBeNull();
        expect(target.textContent).toContain("This image format is not supported.");
        expect(addButton(target)!.disabled).toBe(false);
        expect(document.activeElement).toBe(addButton(target));
    });

    it("sets nothing when a conversion ends after the field was unmounted", async () => {
        let finish!: (blob: Blob) => void;
        convert.mockReturnValue(new Promise((resolve) => (finish = resolve)));
        const { target, state, component } = mountField();
        await choose(target, image("IMG_1.heic", "image/heic"));
        await vi.waitFor(() => expect(convert).toHaveBeenCalled());

        await unmount(component);
        mounted.length = 0;
        finish(new Blob(["jpeg"], { type: "image/jpeg" }));
        await settle();

        expect(state.file).toBeNull();
        expect(created.size).toBe(0);
    });

    it("revokes a shown preview when it is unmounted", async () => {
        const { target, component } = mountField();
        await choose(target, image("a.png", "image/png"));
        const url = target.querySelector("img")!.getAttribute("src")!;

        await unmount(component);
        mounted.length = 0;

        expect(revoked).toContain(url);
    });

    it("keeps the file and shows an error from outside under it", async () => {
        const { target, state } = mountField({ error: "This image format is not supported. Use JPEG, PNG or WebP." });
        await choose(target, image("a.png", "image/png"));

        expect(state.file?.name).toBe("a.png");
        expect(target.textContent).toContain("This image format is not supported.");
        const remove = removeButton(target)!;
        expect(document.getElementById(remove.getAttribute("aria-describedby")!)!.textContent).toContain(
            "not supported",
        );
    });

    it("still shows the name and Remove image when the preview cannot be drawn", async () => {
        const { target } = mountField();
        await choose(target, image("broken.png", "image/png"));

        target.querySelector("img")!.dispatchEvent(new Event("error"));
        await settle();

        expect(target.querySelector("img")).toBeNull();
        expect(target.textContent).toContain("broken.png");
        expect(removeButton(target)).toBeDefined();
    });

    it("focuses Remove image while a file is selected and Add image otherwise", async () => {
        const { target, state } = mountField();
        state.focus();
        expect(document.activeElement).toBe(addButton(target));

        await choose(target, image("a.png", "image/png"));
        (document.activeElement as HTMLElement).blur();
        state.focus();
        expect(document.activeElement).toBe(removeButton(target));
    });

    it("disables its controls when told to", async () => {
        const { target } = mountField({ disabled: true });

        expect(addButton(target)!.disabled).toBe(true);
    });
});
