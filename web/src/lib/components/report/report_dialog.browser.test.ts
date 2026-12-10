import { flushSync, mount, tick, unmount } from "svelte";
import { addMessages, init } from "svelte-i18n";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import { closeReport, openReport, type ReportTarget } from "#lib/stores/report_dialog_store.svelte.ts";
import ReportHost from "./report_host.svelte";

const navigation = vi.hoisted(() => ({ handlers: [] as Array<(event: unknown) => void> }));
const convert = vi.hoisted(() => vi.fn());

vi.mock("$app/navigation", () => ({
    goto: vi.fn(),
    refreshAll: vi.fn(() => Promise.resolve()),
    beforeNavigate: vi.fn((handler: (event: unknown) => void) => {
        navigation.handlers.push(handler);
    }),
}));
vi.mock("$app/state", () => ({
    page: { params: {}, url: new URL("https://wanderer.test/trail/view/@bob@wanderer.test/ttttttttttttttt") },
}));
vi.mock("heic2any", () => ({ default: convert }));

const base: Omit<ReportTarget, "returnFocus"> = {
    kind: "trail",
    id: "ttttttttttttttt",
    title: "Ridge walk",
    acct: "bob@wanderer.test",
    authorId: "bbbbbbbbbbbbbbb",
};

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

beforeEach(() => {
    window.scrollTo = vi.fn() as unknown as typeof window.scrollTo;
    URL.createObjectURL = vi.fn(() => "blob:test/1");
    URL.revokeObjectURL = vi.fn();
    navigation.handlers.length = 0;
    convert.mockReset();
});

afterEach(async () => {
    closeReport();
    await Promise.all(mounted.splice(0).map((component) => unmount(component)));
    document.body.replaceChildren();
    vi.unstubAllGlobals();
});

async function settle() {
    for (let i = 0; i < 6; i++) await tick();
}

async function openDialog(extra: Partial<ReportTarget> = {}) {
    if (!mounted.length) {
        const target = document.createElement("div");
        document.body.append(target);
        mounted.push(mount(ReportHost, { target }));
    }
    openReport({ ...base, ...extra });
    flushSync();
    await settle();
}

const dialog = () => document.querySelector<HTMLDialogElement>("dialog[open]")!;
const title = () => dialog()?.querySelector("h3")?.textContent?.trim();
const buttonNamed = (name: string) =>
    [...dialog().querySelectorAll<HTMLButtonElement>("button")].find((b) => b.textContent?.trim() === name)!;
const sendButton = () => buttonNamed("Send report");
const textarea = () => dialog().querySelector("textarea")!;
const radios = () => [...dialog().querySelectorAll<HTMLInputElement>("input[type=radio]")];
const alertText = () => dialog().querySelector('[role="alert"]')!.textContent!.trim();

function chooseCategory(label: string) {
    const row = [...dialog().querySelectorAll("label")].find(
        (candidate) => candidate.querySelector("span.block")?.textContent?.trim() === label,
    )!;
    row.querySelector<HTMLInputElement>("input")!.click();
    flushSync();
}

function write(text: string) {
    textarea().value = text;
    textarea().dispatchEvent(new Event("input", { bubbles: true }));
    flushSync();
}

async function pickImage(file: File) {
    const input = dialog().querySelector<HTMLInputElement>("input[type=file]")!;
    Object.defineProperty(input, "files", { configurable: true, value: [file] });
    input.dispatchEvent(new Event("change", { bubbles: true }));
    await settle();
}

async function send() {
    sendButton().click();
    await settle();
}

function pendingFetch() {
    const pending: Array<{ init?: RequestInit; resolve: (response: Response) => void }> = [];
    const fetch = vi.fn(
        (_url: RequestInfo | URL, init?: RequestInit) =>
            new Promise<Response>((resolve, reject) => {
                pending.push({ init, resolve });
                init?.signal?.addEventListener("abort", () => reject(new DOMException("aborted", "AbortError")));
            }),
    );
    vi.stubGlobal("fetch", fetch);
    return { fetch, pending };
}

function stubFetch(handler: () => Response | Promise<Response>) {
    const fetch = vi.fn(async (_url: RequestInfo | URL, _init?: RequestInit) => handler());
    vi.stubGlobal("fetch", fetch);
    return fetch;
}

async function fillAndSend() {
    chooseCategory("Spam");
    write("An advertisement");
    await send();
}

describe("target box", () => {
    it.each([
        ["trail", "Report trail"],
        ["list", "Report list"],
        ["summit_log", "Report summit log"],
        ["comment", "Report comment"],
        ["actor", "Report profile"],
    ] as const)("titles a %s dialog %s", async (kind, expected) => {
        await openDialog({ kind });

        expect(title()).toBe(expected);
    });

    it("names target and author and is the description of the dialog", async () => {
        await openDialog();

        const description = document.getElementById(dialog().getAttribute("aria-describedby")!)!;
        expect(description.textContent).toContain("Ridge walk");
        expect(description.textContent).toContain("by bob@wanderer.test");
        expect(dialog().getAttribute("aria-labelledby")).toBe(dialog().querySelector("h3")!.id);
    });

    it("shows only the handle for a profile", async () => {
        await openDialog({ kind: "actor", title: "Bob the Hiker", acct: "@bob@wanderer.test" });

        const description = document.getElementById(dialog().getAttribute("aria-describedby")!)!;
        expect(description.textContent).toContain("Bob the Hiker");
        expect(description.textContent).toContain("@bob@wanderer.test");
        expect(description.textContent).not.toContain("by ");
    });

    it("leaves out the author line when the record names none", async () => {
        await openDialog({ acct: "" });

        const description = document.getElementById(dialog().getAttribute("aria-describedby")!)!;
        expect(description.textContent!.trim()).toBe("Ridge walk");
    });

    it("renders markup in a name and a handle as text", async () => {
        await openDialog({
            title: '<script id="injected">window.__pwned = 1</script><img src=x onerror="window.__pwned = 2">',
            acct: '<b id="bold">x</b>@a.test',
        });

        expect(dialog().querySelector("script, img[src=x], #bold")).toBeNull();
        expect(dialog().textContent).toContain('<script id="injected">');
        expect((window as unknown as { __pwned?: number }).__pwned).toBeUndefined();
    });
});

describe("form layout", () => {
    it("opens with the first category focused and nothing chosen", async () => {
        await openDialog();

        expect(radios()).toHaveLength(5);
        expect(radios().some((radio) => radio.checked)).toBe(false);
        expect(document.activeElement).toBe(radios()[0]);
        expect(textarea().value).toBe("");
        expect(dialog().querySelector("img")).toBeNull();
        expect(sendButton().disabled).toBe(false);
    });

    it("orders target box, categories, comment, image and recipient line", async () => {
        await openDialog();

        const parts = [
            dialog().querySelector("[id$='-target']")!,
            dialog().querySelector("fieldset fieldset, form fieldset fieldset")!,
            textarea(),
            dialog().querySelector("[role=group]")!,
            [...dialog().querySelectorAll("p")].find((p) => p.textContent?.includes("goes to the admins"))!,
        ];
        for (let i = 1; i < parts.length; i++) {
            expect(parts[i - 1].compareDocumentPosition(parts[i]) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
        }
    });

    it("lists the five categories in order with an explanation each", async () => {
        await openDialog();

        const names = [...dialog().querySelectorAll("label span.block:first-child")].map((span) => span.textContent?.trim());
        expect(names).toEqual(["Spam", "Illegal content", "Harassment", "Sexual content", "Other"]);
        expect(dialog().textContent).toContain("Ads, scams, or the same unwanted content posted again and again.");
    });

    it("says who receives the report in a wrapper that can grow, and nowhere else", async () => {
        await openDialog();

        const line = [...dialog().querySelectorAll("p")].find((p) =>
            p.textContent?.includes("Your report goes to the admins of this server. The author is not told."),
        )!;
        expect(line).toBeDefined();
        expect(line.parentElement!.classList.contains("space-y-2")).toBe(true);
        expect(line.parentElement!.firstElementChild).toBe(line);
    });

    it("scrolls the body inside the dialog and keeps the footer outside the scroll area", async () => {
        await openDialog();

        const scroller = dialog().querySelector(".overflow-y-auto")!;
        expect(scroller.className).toContain("max-h-[calc(100dvh-14rem)]");
        expect(scroller.contains(sendButton())).toBe(false);
        expect(scroller.contains(textarea())).toBe(true);
    });

    it("gives the body less height while a footer message is shown", async () => {
        stubFetch(() => Response.json({ message: "boom" }, { status: 500 }));
        await openDialog();
        const scroller = () => dialog().querySelector(".overflow-y-auto")!;
        expect(scroller().className).toContain("max-h-[calc(100dvh-14rem)]");

        chooseCategory("Spam");
        write("x");
        await send();
        await vi.waitFor(() => expect(alertText()).not.toBe(""));

        expect(scroller().className).toContain("max-h-[calc(100dvh-18rem)]");
        expect(scroller().className).not.toContain("max-h-[calc(100dvh-14rem)]");
    });

    it("limits the textarea to five rows and the limit", async () => {
        await openDialog();

        expect(textarea().rows).toBe(5);
        expect(textarea().getAttribute("maxlength")).toBe("1000");
        expect(textarea().required).toBe(true);
        expect(dialog().querySelector(`label[for="${textarea().id}"]`)?.textContent).toContain("Comment");
    });
});

describe("validation", () => {
    it("sends nothing and shows both errors for an empty form, with the category error above the rows", async () => {
        const fetch = stubFetch(() => Response.json({ id: "r" }));
        await openDialog();

        await send();

        const fieldset = dialog().querySelector("fieldset fieldset")!;
        const error = [...fieldset.querySelectorAll("p")].find((p) => p.textContent?.includes("Choose what is wrong."))!;
        expect(error).toBeDefined();
        expect(fieldset.querySelector("legend")!.nextElementSibling).toBe(error);
        expect(error.compareDocumentPosition(radios()[0]) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
        expect(fieldset.getAttribute("aria-describedby")).toContain(error.id);
        expect(dialog().textContent).toContain("Write a comment so the admins know what is wrong.");
        expect(document.activeElement).toBe(radios()[0]);
        expect(fetch).not.toHaveBeenCalled();
    });

    it("shows one error and keeps the comment when only the category is missing", async () => {
        stubFetch(() => Response.json({ id: "r" }));
        await openDialog();
        write("Kept text");

        await send();

        expect(dialog().textContent).toContain("Choose what is wrong.");
        expect(dialog().textContent).not.toContain("Write a comment so the admins");
        expect(textarea().value).toBe("Kept text");
    });

    it("focuses the comment when only the comment is missing, and counts spaces as empty", async () => {
        const fetch = stubFetch(() => Response.json({ id: "r" }));
        await openDialog();
        chooseCategory("Harassment");
        write("   \n  ");

        await send();

        expect(dialog().textContent).toContain("Write a comment so the admins know what is wrong.");
        expect(dialog().textContent).not.toContain("Choose what is wrong.");
        expect(document.activeElement).toBe(textarea());
        expect(textarea().getAttribute("aria-invalid")).toBe("true");
        expect(radios().find((radio) => radio.checked)?.value).toBe("harassment");
        expect(fetch).not.toHaveBeenCalled();
    });

    it("clears an error line when its field changes", async () => {
        await openDialog();
        await send();

        chooseCategory("Other");
        expect(dialog().textContent).not.toContain("Choose what is wrong.");
        expect(dialog().textContent).toContain("Write a comment so the admins");
        write("now");
        expect(dialog().textContent).not.toContain("Write a comment so the admins");
        expect(textarea().getAttribute("aria-invalid")).toBeNull();
    });

    it("does not send on Enter in the comment", async () => {
        const fetch = stubFetch(() => Response.json({ id: "r" }));
        await openDialog();
        chooseCategory("Spam");
        write("one");

        const enter = new KeyboardEvent("keydown", { key: "Enter", bubbles: true, cancelable: true });
        textarea().dispatchEvent(enter);
        await settle();

        expect(enter.defaultPrevented).toBe(false);
        expect(fetch).not.toHaveBeenCalled();
        expect(title()).toBe("Report trail");
    });
});

describe("counter", () => {
    const counter = () => dialog().querySelector<HTMLElement>("[id$='-counter']")!;

    it("is empty at 101 left and shows 100 left", async () => {
        await openDialog();

        write("a".repeat(899));
        expect(counter().textContent!.trim()).toBe("");
        write("a".repeat(900));
        expect(counter().textContent!.trim()).toBe("100 characters left");
    });

    it("uses the singular at 1 and the error color at 0", async () => {
        await openDialog();

        write("a".repeat(999));
        expect(counter().textContent!.trim()).toBe("1 character left");
        expect(counter().className).not.toContain("text-red-600");
        write("a".repeat(1000));
        expect(counter().textContent!.trim()).toBe("0 characters left");
        expect(counter().className).toContain("text-red-600");
        expect(counter().querySelector(".fa-circle-exclamation")).not.toBeNull();
    });

    it("describes the textarea and is not a live region", async () => {
        await openDialog();

        expect(textarea().getAttribute("aria-describedby")!.split(" ")).toContain(counter().id);
        expect(counter().closest("[aria-live], [role=status], [role=alert]")).toBeNull();
    });
});

describe("sending", () => {
    it("disables the controls and announces it, while Cancel and the close button stay usable", async () => {
        const { pending } = pendingFetch();
        await openDialog();
        await fillAndSend();

        expect(dialog().querySelector("form")!.getAttribute("aria-busy")).toBe("true");
        expect(sendButton().disabled).toBe(true);
        expect(textarea().disabled).toBe(true);
        expect(radios().every((radio) => radio.matches(":disabled"))).toBe(true);
        expect(buttonNamed("Add image").disabled).toBe(true);
        expect(buttonNamed("Cancel").disabled).toBe(false);
        expect(dialog().querySelector('[role="status"].sr-only')!.textContent).toBe("Sending report");
        expect(pending).toHaveLength(1);
        expect(pending[0].init!.signal!.aborted).toBe(false);
    });

    it("sends the image with the report", async () => {
        const fetch = stubFetch(() => Response.json({ id: "r" }));
        await openDialog();
        chooseCategory("Spam");
        write("With picture");
        await pickImage(new File(["x"], "photo.png", { type: "image/png" }));

        await send();

        const form = fetch.mock.calls[0][1]!.body as FormData;
        expect([...form.keys()].sort()).toEqual(["attachment", "category", "comment", "target_id", "target_kind"]);
        expect((form.get("attachment") as File).name).toBe("photo.png");
    });

    it("keeps Send report disabled while an image converts", async () => {
        let finish!: (blob: Blob) => void;
        convert.mockReturnValue(new Promise((resolve) => (finish = resolve)));
        const fetch = stubFetch(() => Response.json({ id: "r" }));
        await openDialog();
        chooseCategory("Spam");
        write("x");

        await pickImage(new File(["x"], "IMG_1.heic", { type: "image/heic" }));
        expect(sendButton().disabled).toBe(true);
        sendButton().click();
        await settle();
        expect(fetch).not.toHaveBeenCalled();

        finish(new Blob(["jpeg"], { type: "image/jpeg" }));
        await vi.waitFor(() => expect(sendButton().disabled).toBe(false));
    });

    it("switches to Report sent, focuses the title and announces the lead in the status wrapper", async () => {
        stubFetch(() => Response.json({ id: "r" }));
        await openDialog();
        const status = dialog().querySelector('[role="status"]')!;
        expect(status.textContent).toBe("");

        await fillAndSend();

        expect(title()).toBe("Report sent");
        expect(document.activeElement).toBe(dialog().querySelector("h3"));
        expect(dialog().querySelector('[role="status"]')).toBe(status);
        expect(status.textContent).toContain("The admins of this server will review your report.");
        expect(dialog().getAttribute("aria-describedby")).toBe(status.id);
        expect(dialog().querySelector("form")).toBeNull();
    });
});

describe("leaving", () => {
    async function dirtyDialog(extra: Partial<ReportTarget> = {}) {
        await openDialog(extra);
        chooseCategory("Illegal content");
        write("Draft that must not survive");
        await pickImage(new File(["x"], "draft.png", { type: "image/png" }));
    }

    function expectEmptyForm(expectedTitle = "Report trail") {
        expect(title()).toBe(expectedTitle);
        expect(textarea().value).toBe("");
        expect(radios().some((radio) => radio.checked)).toBe(false);
        expect(dialog().querySelector("img")).toBeNull();
        expect(dialog().textContent).not.toContain("draft.png");
        expect(dialog().querySelector('[role="alert"]')!.textContent!.trim()).toBe("");
    }

    it.each([
        ["Cancel", () => buttonNamed("Cancel").click()],
        ["the close button", () => dialog().querySelector<HTMLButtonElement>("button.btn-icon")!.click()],
        ["Escape", () => dialog().close()],
    ])("discards everything on %s, aborts the request and returns focus", async (_name, leave) => {
        const { pending } = pendingFetch();
        const opener = document.createElement("button");
        document.body.append(opener);
        await dirtyDialog({ returnFocus: opener });
        await send();
        expect(pending).toHaveLength(1);

        leave();
        await settle();

        expect(document.querySelector("dialog")).toBeNull();
        expect(pending[0].init!.signal!.aborted).toBe(true);
        expect(document.activeElement).toBe(opener);
        expect(URL.revokeObjectURL).toHaveBeenCalled();

        await openDialog();
        expectEmptyForm();
    });

    it("discards everything on a navigation and shows an empty form afterwards", async () => {
        const fetch = pendingFetch();
        await dirtyDialog();
        await send();
        expect(navigation.handlers.length).toBeGreaterThan(0);

        navigation.handlers.forEach((handler) => handler({ type: "link" }));
        await settle();

        expect(document.querySelector("dialog")).toBeNull();
        expect(fetch.pending[0].init!.signal!.aborted).toBe(true);

        await openDialog({ kind: "list", title: "Another" });
        expectEmptyForm("Report list");
    });

    it("shows an empty form of the form stage after Report sent was closed", async () => {
        stubFetch(() => Response.json({ id: "r" }));
        await openDialog();
        await fillAndSend();
        expect(title()).toBe("Report sent");

        buttonNamed("Done").click();
        await settle();
        await openDialog();

        expectEmptyForm();
    });

    it("ignores the answer of a request of a dialog that was closed", async () => {
        const { pending } = pendingFetch();
        await openDialog();
        await fillAndSend();

        buttonNamed("Cancel").click();
        await settle();
        await openDialog({ id: "second0000000000", title: "Second trail" });
        pending[0].resolve(Response.json({ id: "late" }));
        await settle();

        expect(title()).toBe("Report trail");
        expect(dialog().textContent).toContain("Second trail");
        expect(dialog().querySelector("form")).not.toBeNull();
        expect(textarea().value).toBe("");
    });
});

describe("refusals", () => {
    const refusal = (data: object, status = 400) => () => Response.json({ status, message: "refused", data }, { status });

    const cases = [
        {
            code: "duplicate",
            response: refusal({ report: { code: "report_duplicate" } }),
            message: "You already reported this in this category. If something else applies, choose a different category.",
            place: "footer",
            focus: () => radios().find((radio) => radio.checked),
        },
        {
            code: "rate_limited",
            response: refusal({ report: { code: "report_rate_limited" } }),
            message: "You sent too many reports. Try again later.",
            place: "footer",
            focus: () => sendButton(),
        },
        {
            code: "unavailable",
            response: refusal({ report: { code: "target_unavailable" } }),
            message: "This item is no longer available, so it can't be reported.",
            place: "footer",
            focus: () => sendButton(),
        },
        {
            code: "own_content",
            response: refusal({ report: { code: "own_content" } }),
            message: "You can't report your own content.",
            place: "footer",
            focus: () => sendButton(),
        },
        {
            code: "generic (500)",
            response: () => Response.json({ message: "boom" }, { status: 500 }),
            message: "Your report could not be sent. Please try again.",
            place: "footer",
            focus: () => sendButton(),
        },
        {
            code: "generic (answer without JSON)",
            response: () => new Response("<html>bad gateway</html>", { status: 400 }),
            message: "Your report could not be sent. Please try again.",
            place: "footer",
            focus: () => sendButton(),
        },
        {
            code: "generic (unknown code)",
            response: refusal({ report: { code: "something_new" } }),
            message: "Your report could not be sent. Please try again.",
            place: "footer",
            focus: () => sendButton(),
        },
        {
            code: "comment_long",
            response: refusal({ comment: { code: "validation_max_text_constraint" } }),
            message: "The comment is too long. Use at most 1,000 characters.",
            place: "comment",
            focus: () => textarea(),
        },
        {
            code: "comment_required",
            response: refusal({ comment: { code: "validation_required" } }),
            message: "Write a comment so the admins know what is wrong.",
            place: "comment",
            focus: () => textarea(),
        },
        {
            code: "image_type",
            response: refusal({ attachment: { code: "validation_invalid_mime_type" } }),
            message: "This image format is not supported. Use JPEG, PNG or WebP.",
            place: "image",
            focus: () => buttonNamed("Remove image"),
        },
        {
            code: "image_size",
            response: refusal({ attachment: { code: "validation_file_size_limit" } }),
            message: "The image is larger than 10 MB. Choose a smaller one.",
            place: "image",
            focus: () => buttonNamed("Remove image"),
        },
    ];

    async function openFilled() {
        await openDialog();
        chooseCategory("Harassment");
        write("Keep this text");
        await pickImage(new File(["x"], "keep.png", { type: "image/png" }));
    }

    function placeOf(message: string) {
        return {
            inAlert: alertText().includes(message),
            inComment: dialog().querySelector("[id$='-comment-error']")!.textContent!.includes(message),
            inImage: dialog().querySelector("[role=group]")!.textContent!.includes(message),
        };
    }

    it.each(cases)("shows $code in its place and focuses the next step", async ({ response, message, place, focus }) => {
        stubFetch(response);
        await openFilled();

        await send();
        await vi.waitFor(() => expect(sendButton().disabled).toBe(false));
        await settle();

        expect(placeOf(message)).toEqual({
            inAlert: place === "footer",
            inComment: place === "comment",
            inImage: place === "image",
        });
        expect(focus()).toBeDefined();
        expect(document.activeElement).toBe(focus());
    });

    it.each(cases)("keeps the input after $code and sends the same values again", async ({ response }) => {
        const fetch = stubFetch(response);
        await openFilled();

        await send();
        await vi.waitFor(() => expect(sendButton().disabled).toBe(false));

        expect(title()).toBe("Report trail");
        expect(textarea().value).toBe("Keep this text");
        expect(radios().find((radio) => radio.checked)?.value).toBe("harassment");
        expect(dialog().textContent).toContain("keep.png");
        expect(textarea().disabled).toBe(false);
        expect(radios().every((radio) => !radio.matches(":disabled"))).toBe(true);
        expect(buttonNamed("Remove image").disabled).toBe(false);
        expect(dialog().querySelectorAll('[role="alert"] p').length).toBeLessThanOrEqual(1);

        await send();
        expect(fetch).toHaveBeenCalledTimes(2);
        const [first, second] = fetch.mock.calls.map(([, init]) => Object.fromEntries(init!.body as FormData));
        expect({ ...second, attachment: (second.attachment as File).name }).toEqual({
            ...first,
            attachment: (first.attachment as File).name,
        });
    });

    it("shows generic for a rejected fetch", async () => {
        vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new TypeError("Failed to fetch")));
        await openFilled();

        await send();
        await vi.waitFor(() => expect(alertText()).toContain("Your report could not be sent. Please try again."));
        await vi.waitFor(() => expect(document.activeElement).toBe(sendButton()));
    });

    it("describes the category group by the duplicate message and drops it when the category changes", async () => {
        stubFetch(refusal({ report: { code: "report_duplicate" } }));
        await openFilled();
        await send();
        await vi.waitFor(() => expect(alertText()).toContain("You already reported this"));

        const alert = dialog().querySelector('[role="alert"]')!;
        const fieldset = dialog().querySelector("fieldset fieldset")!;
        expect(fieldset.getAttribute("aria-describedby")).toContain(alert.id);

        chooseCategory("Spam");
        expect(alertText()).toBe("");
        expect(fieldset.getAttribute("aria-describedby")).toBeNull();
    });

    it("keeps a footer message when something else than the category changes", async () => {
        stubFetch(refusal({ report: { code: "report_rate_limited" } }));
        await openFilled();
        await send();
        await vi.waitFor(() => expect(alertText()).toContain("too many reports"));

        write("changed");

        expect(alertText()).toContain("too many reports");
    });

    it("clears the footer when a new send starts, before the request answers", async () => {
        const answers = [refusal({ report: { code: "report_rate_limited" } })];
        const unanswered: Array<(response: Response) => void> = [];
        vi.stubGlobal(
            "fetch",
            vi.fn(async () => {
                const next = answers.shift();
                if (next) return next();
                return new Promise<Response>((resolve) => unanswered.push(resolve));
            }),
        );
        await openFilled();
        await send();
        await vi.waitFor(() => expect(alertText()).toContain("too many reports"));

        await send();

        expect(unanswered).toHaveLength(1);
        expect(alertText()).toBe("");
        expect(sendButton().disabled).toBe(true);
    });

    it("clears an image message when the image is removed", async () => {
        stubFetch(refusal({ attachment: { code: "validation_file_size_limit" } }));
        await openFilled();
        await send();
        await vi.waitFor(() => expect(dialog().querySelector("[role=group]")!.textContent).toContain("larger than 10 MB"));

        buttonNamed("Remove image").click();
        await settle();

        expect(dialog().querySelector("[role=group]")!.textContent).not.toContain("larger than 10 MB");
    });

    it("shows no toast, only the message inside the dialog", async () => {
        stubFetch(refusal({ report: { code: "report_duplicate" } }));
        await openFilled();
        await send();

        expect(dialog().contains(document.querySelector('[role="alert"]'))).toBe(true);
        expect(document.querySelectorAll('[role="alert"]')).toHaveLength(1);
    });
});
