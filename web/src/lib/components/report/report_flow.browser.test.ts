import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Trail } from "#lib/models/trail.ts";
import { closeReport } from "#lib/stores/report_dialog_store.svelte.ts";
import { currentUser } from "#lib/stores/user_store.ts";
import TrailDropdown from "../trail/trail_dropdown.svelte";
import ReportHost from "./report_host.svelte";

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn(),
}));
vi.mock("$app/state", () => ({
    page: { params: {}, url: new URL("https://wanderer.test/trail/view/@bob@wanderer.test/ttttttttttttttt") },
}));
vi.mock("$app/env/public", () => ({
    PUBLIC_POCKETBASE_URL: "http://backend.example",
    PUBLIC_PRIVATE_INSTANCE: undefined,
    PUBLIC_DISABLE_SIGNUP: undefined,
    PUBLIC_MAP_MAX_POLYLINES: undefined,
}));
// The menu mounts these dialogs although the test never opens them.
vi.mock("../list/list_search_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_export_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_bulk_edit_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_send_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_share_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_duplicate_modal.svelte", () => ({ default: () => {} }));
vi.mock("../trail/trail_merge_modal.svelte", () => ({ default: () => {} }));
vi.mock("#lib/components/trail/trail_merge_dialog.svelte", () => ({ default: () => {} }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));

const AUTHOR = "bbbbbbbbbbbbbbb";
const VIEWER = "vvvvvvvvvvvvvvv";

const trail = {
    id: "ttttttttttttttt",
    name: "Ridge walk",
    author: AUTHOR,
    iri: "https://wanderer.test/api/v1/trail/ttttttttttttttt",
    gpx: "ridge.gpx",
    public: true,
    expand: { author: { id: AUTHOR, preferred_username: "bob" } },
} as unknown as Trail;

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
    // The menu uses fly transitions, which need the Web Animations API.
    Element.prototype.animate = vi.fn(() => ({
        cancel: vi.fn(),
        finish: vi.fn(),
        finished: Promise.resolve(),
        set onfinish(handler: (() => void) | null) {
            if (handler) queueMicrotask(handler);
        },
    })) as unknown as typeof Element.prototype.animate;
});

beforeEach(() => {
    window.scrollTo = vi.fn() as unknown as typeof window.scrollTo;
    URL.createObjectURL = vi.fn(() => "blob:test/1");
    URL.revokeObjectURL = vi.fn();
    currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: VIEWER } as never);
});

afterEach(async () => {
    closeReport();
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.unstubAllGlobals();
    vi.clearAllMocks();
    currentUser.set(null as never);
});

async function settle() {
    for (let i = 0; i < 5; i++) await tick();
}

function mountMenu(props: { mode?: "overview" | "multi-select"; trails?: Set<Trail> } = {}) {
    const target = document.createElement("div");
    document.body.append(target);
    mounted.push(
        mount(TrailDropdown, {
            target,
            props: { mode: "overview", trails: new Set([trail]), ...props },
        }),
        mount(ReportHost, { target }),
    );
    flushSync();
    return target;
}

const trigger = (target: HTMLElement) => target.querySelector<HTMLButtonElement>('button[aria-label="Open actions menu"], button[aria-label="Open dropdown"]')!;
const menuTexts = (target: HTMLElement) =>
    [...target.querySelectorAll('[role="menuitem"]')].map((item) => item.textContent?.trim());
const dialog = (target: HTMLElement) => target.querySelector<HTMLDialogElement>("dialog[id$=\"-report-dialog\"]");
const title = (target: HTMLElement) => dialog(target)?.querySelector("h3")?.textContent?.trim();
const sendButton = (target: HTMLElement) =>
    [...dialog(target)!.querySelectorAll<HTMLButtonElement>("button")].find(
        (candidate) => candidate.textContent?.trim() === "Send report",
    )!;
const alert = (target: HTMLElement) => dialog(target)!.querySelector('[role="alert"]')!;

async function openMenu(target: HTMLElement) {
    trigger(target).click();
    await settle();
}

async function openReportDialog(target: HTMLElement) {
    await openMenu(target);
    [...target.querySelectorAll<HTMLElement>('[role="menuitem"]')]
        .find((item) => item.textContent?.trim() === "Report trail")!
        .click();
    await settle();
}

function chooseCategory(target: HTMLElement, label: string) {
    const row = [...dialog(target)!.querySelectorAll("label")].find((candidate) =>
        candidate.querySelector("span.block")?.textContent?.trim() === label,
    )!;
    row.querySelector<HTMLInputElement>("input")!.click();
    flushSync();
}

function writeComment(target: HTMLElement, text: string) {
    const textarea = dialog(target)!.querySelector("textarea")!;
    textarea.value = text;
    textarea.dispatchEvent(new Event("input", { bubbles: true }));
    flushSync();
}

function stubFetch(handler: () => Response | Promise<Response>) {
    const fetch = vi.fn(async (_url: RequestInfo | URL, _init?: RequestInit) => handler());
    // Opening the trail menu asks the server for its features; only the other requests are counted.
    vi.stubGlobal("fetch", (url: RequestInfo | URL, init?: RequestInit) =>
        String(url).startsWith("/.well-known/nodeinfo/") ? Promise.resolve(Response.json({})) : fetch(url, init),
    );
    return fetch;
}

describe("report menu item", () => {
    it("is offered to a signed-in user on somebody else's trail", async () => {
        const target = mountMenu();
        await openMenu(target);

        const texts = menuTexts(target);
        expect(texts).toContain("Report trail");
        expect(texts.indexOf("Report trail")).toBeGreaterThan(texts.indexOf("Print"));
    });

    it("is missing for the owner of the trail", async () => {
        currentUser.set({ id: "uuuuuuuuuuuuuuu", actor: AUTHOR } as never);
        const target = mountMenu();
        await openMenu(target);

        expect(menuTexts(target)).not.toContain("Report trail");
    });

    it("is missing for a signed-out viewer", async () => {
        currentUser.set(null as never);
        const target = mountMenu();
        await openMenu(target);

        expect(menuTexts(target).length).toBeGreaterThan(0);
        expect(menuTexts(target)).not.toContain("Report trail");
    });

    it("is missing in the multi-select menu, also with one selected trail", async () => {
        const target = mountMenu({ mode: "multi-select" });
        await openMenu(target);

        expect(menuTexts(target).length).toBeGreaterThan(0);
        expect(menuTexts(target)).not.toContain("Report trail");
    });
});

describe("report dialog", () => {
    it("sends the report and then says it was sent", async () => {
        const fetch = stubFetch(() => Response.json({ id: "rrrrrrrrrrrrrrr" }));
        const target = mountMenu();
        await openReportDialog(target);

        expect(title(target)).toBe("Report trail");
        expect(dialog(target)!.textContent).toContain("Ridge walk");
        expect(dialog(target)!.textContent).toContain("by @bob@wanderer.test");
        expect([...dialog(target)!.querySelectorAll<HTMLInputElement>("input[type=radio]")].some((r) => r.checked)).toBe(false);

        chooseCategory(target, "Spam");
        writeComment(target, "  This is an ad.  ");
        sendButton(target).click();
        await vi.waitFor(() => expect(title(target)).toBe("Report sent"));

        expect(fetch).toHaveBeenCalledTimes(1);
        const [url, init] = fetch.mock.calls[0];
        expect(String(url)).toBe("/api/v1/report/form");
        expect(init?.method).toBe("PUT");
        const form = init?.body as FormData;
        expect([...form.keys()].sort()).toEqual(["category", "comment", "target_id", "target_kind"]);
        expect(Object.fromEntries(form)).toEqual({
            target_kind: "trail",
            target_id: trail.id,
            category: "spam",
            comment: "  This is an ad.  ",
        });

        expect(dialog(target)!.textContent).toContain("The admins of this server will review your report.");
        expect(dialog(target)!.querySelector("form")).toBeNull();
        await vi.waitFor(() => expect(document.activeElement).toBe(dialog(target)!.querySelector("h3")));
    });

    it("sends an optional image as a fifth field", async () => {
        const fetch = stubFetch(() => Response.json({ id: "rrrrrrrrrrrrrrr" }));
        const target = mountMenu();
        await openReportDialog(target);
        chooseCategory(target, "Sexual content");
        writeComment(target, "See the picture");

        const input = dialog(target)!.querySelector<HTMLInputElement>("input[type=file]")!;
        const picture = new File(["png"], "evidence.png", { type: "image/png" });
        Object.defineProperty(input, "files", { configurable: true, value: [picture] });
        input.dispatchEvent(new Event("change", { bubbles: true }));
        await settle();
        sendButton(target).click();
        await vi.waitFor(() => expect(title(target)).toBe("Report sent"));

        const form = fetch.mock.calls[0][1]?.body as FormData;
        expect([...form.keys()].sort()).toEqual(["attachment", "category", "comment", "target_id", "target_kind"]);
        expect((form.get("attachment") as File).name).toBe("evidence.png");
    });

    it("forwards the share token of the page", async () => {
        const { page } = await import("$app/state");
        const params = (page.url as URL).searchParams;
        params.set("share", "token123");
        try {
            const fetch = stubFetch(() => Response.json({ id: "rrrrrrrrrrrrrrr" }));
            const target = mountMenu();
            await openReportDialog(target);
            chooseCategory(target, "Other");
            writeComment(target, "x");
            sendButton(target).click();
            await vi.waitFor(() => expect(fetch).toHaveBeenCalled());

            expect(String(fetch.mock.calls[0][0])).toBe("/api/v1/report/form?share=token123");
        } finally {
            params.delete("share");
        }
    });

    it("asks for a category and a comment before sending anything", async () => {
        const fetch = stubFetch(() => Response.json({ id: "rrrrrrrrrrrrrrr" }));
        const target = mountMenu();
        await openReportDialog(target);

        sendButton(target).click();
        await settle();
        expect(dialog(target)!.textContent).toContain("Choose what is wrong.");
        expect(document.activeElement).toBe(dialog(target)!.querySelector("input[type=radio]"));

        chooseCategory(target, "Harassment");
        expect(dialog(target)!.textContent).not.toContain("Choose what is wrong.");
        writeComment(target, "   ");
        sendButton(target).click();
        await settle();
        expect(dialog(target)!.textContent).toContain("Write a comment so the admins know what is wrong.");
        expect(document.activeElement).toBe(dialog(target)!.querySelector("textarea"));
        writeComment(target, "now there is text");
        expect(dialog(target)!.textContent).not.toContain("Write a comment so the admins know what is wrong.");
        writeComment(target, "   ");

        expect(fetch).not.toHaveBeenCalled();
        expect(title(target)).toBe("Report trail");
    });

    it("keeps the input and shows one error when the request fails", async () => {
        stubFetch(() => Response.json({ message: "boom" }, { status: 500 }));
        const target = mountMenu();
        await openReportDialog(target);
        chooseCategory(target, "Illegal content");
        writeComment(target, "Keep this text");
        sendButton(target).click();
        await vi.waitFor(() =>
            expect(alert(target).textContent).toContain("Your report could not be sent. Please try again."),
        );

        await vi.waitFor(() => expect(document.activeElement).toBe(sendButton(target)));
        expect(title(target)).toBe("Report trail");
        expect(dialog(target)!.querySelector("textarea")!.value).toBe("Keep this text");
        expect(dialog(target)!.querySelector<HTMLInputElement>("input[type=radio]:checked")?.value).toBe("illegal");
        expect(sendButton(target).disabled).toBe(false);
    });

    it("discards the input on Cancel and returns focus to the menu trigger", async () => {
        const fetch = stubFetch(() => Response.json({ id: "rrrrrrrrrrrrrrr" }));
        const target = mountMenu();
        await openReportDialog(target);
        chooseCategory(target, "Spam");
        writeComment(target, "gone");

        [...dialog(target)!.querySelectorAll<HTMLButtonElement>("button")]
            .find((candidate) => candidate.textContent?.trim() === "Cancel")!
            .click();
        await settle();

        expect(dialog(target)).toBeNull();
        expect(fetch).not.toHaveBeenCalled();
        expect(document.activeElement).toBe(trigger(target));

        await openReportDialog(target);
        expect(dialog(target)!.querySelector("textarea")!.value).toBe("");
        expect(dialog(target)!.querySelector("input[type=radio]:checked")).toBeNull();
    });

    it("returns focus to the menu trigger after Done", async () => {
        stubFetch(() => Response.json({ id: "rrrrrrrrrrrrrrr" }));
        const target = mountMenu();
        await openReportDialog(target);
        chooseCategory(target, "Spam");
        writeComment(target, "x");
        sendButton(target).click();
        await vi.waitFor(() => expect(title(target)).toBe("Report sent"));

        [...dialog(target)!.querySelectorAll<HTMLButtonElement>("button")]
            .find((candidate) => candidate.textContent?.trim() === "Done")!
            .click();
        await settle();

        expect(dialog(target)).toBeNull();
        expect(document.activeElement).toBe(trigger(target));
    });
});
