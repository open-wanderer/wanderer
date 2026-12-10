import { flushSync, mount, unmount } from "svelte";
import { get } from "svelte/store";
import { addMessages, init, locale } from "svelte-i18n";
import JSZip from "jszip";
import { afterEach, beforeAll, expect, it, vi } from "vitest";
import de from "#lib/i18n/locales/de.json";
import en from "#lib/i18n/locales/en.json";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { fetchGPX } from "#lib/stores/trail_store.ts";
import { saveAs } from "#lib/util/file_util.ts";
import ExportPage from "./+page.svelte";

vi.mock("$env/dynamic/public", () => ({ env: {} }));
vi.mock("#lib/stores/theme_store.ts", async () => ({ theme: (await import("svelte/store")).writable("light") }));
vi.mock("#lib/stores/user_store.ts", async () => ({ currentUser: (await import("svelte/store")).writable({ actor: "owner0000000001" }) }));
vi.mock("#lib/stores/toast_store.svelte.ts", () => ({ show_toast: vi.fn() }));
vi.mock("#lib/stores/trail_store.ts", () => ({ fetchGPX: vi.fn(), trails_upload: vi.fn(), trails_show: vi.fn() }));
vi.mock("#lib/stores/upload_store.svelte.ts", () => ({ processUploadQueue: vi.fn(), enqueueUpload: vi.fn() }));
vi.mock("#lib/util/file_util.ts", async (original) => ({ ...(await original<object>()), saveAs: vi.fn() }));

beforeAll(() => {
    addMessages("en", en);
    addMessages("de", de);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

afterEach(() => {
    vi.restoreAllMocks();
    vi.clearAllMocks();
    vi.unstubAllGlobals();
    locale.set("en");
    document.body.replaceChildren();
});

async function interact(fileFormat: "gpx" | "json", photos: boolean, verify: () => Promise<void>) {
    vi.spyOn(window, "scrollTo").mockImplementation(() => {});
    const { showModal, close } = HTMLDialogElement.prototype;
    HTMLDialogElement.prototype.showModal = function () { this.open = true; };
    HTMLDialogElement.prototype.close = function () { this.open = false; };
    const target = document.createElement("div");
    document.body.append(target);
    const component = mount(ExportPage, { target });
    try {
        flushSync();
        const buttonText = get(locale) === "de" ? de["export-all-trails"] : en["export-all-trails"];
        const button = [...target.querySelectorAll("button")].find((button) => button.textContent?.trim() === buttonText)!;
        button.click(); flushSync();
        const dialog = target.querySelector("dialog[open]")!;
        const select = dialog.querySelector("select")!;
        select.value = fileFormat;
        select.dispatchEvent(new Event("change", { bubbles: true }));
        if (photos) dialog.querySelector<HTMLInputElement>('input[id$="-include-photos-checkbox"]')!.click();
        dialog.querySelector<HTMLInputElement>('input[id$="-include-summit-log-checkbox"]')!.click();
        flushSync();
        dialog.querySelector<HTMLButtonElement>('button[name="save"]')!.click();
        flushSync();
        await verify();
    } finally {
        await unmount(component);
        HTMLDialogElement.prototype.showModal = showModal;
        HTMLDialogElement.prototype.close = close;
    }
}

async function readDownload() {
    await vi.waitFor(() => expect(saveAs).toHaveBeenCalledExactlyOnceWith(expect.any(Blob), expect.stringMatching(/^wanderer-export-\d+\.zip$/)));
    const [blob] = vi.mocked(saveAs).mock.calls[0];
    const bytes = await new Promise<ArrayBuffer>((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(reader.result as ArrayBuffer);
        reader.onerror = reject;
        reader.readAsArrayBuffer(blob);
    });
    return JSZip.loadAsync(bytes);
}

it.each(["gpx", "json"] as const)("keeps both same-named trails' %s, summit CSV and photos in portable directories", async (format) => {
    const name = `../CON / Ridge: ? ${"🌲".repeat(70)}`;
    const records = [1, 2].map((n) => ({
        id: `trail000000000${n}`, name, description: `Original track ${n}`, gpx: "source.gpx",
        photos: [`/first${n}/ridge.jpg`, `/case${n}/Ridge.JPG`, `/device${n}/NUL.jpg`, `/escaped${n}/${encodeURIComponent("..\\a:c?.jpg")}`],
        expand: { waypoints_via_trail: [], summit_logs_via_trail: [{ date: `2026-11-0${n}`, text: `Summit ${n}` }] },
    }));
    vi.mocked(fetchGPX).mockImplementation(async (trail) =>
        `<gpx version="1.1"><trk><trkseg><trkpt lat="${trail.id?.endsWith("1") ? 47 : 48}" lon="8"/><trkpt lat="49" lon="9"/></trkseg></trk></gpx>`);
    const request = vi.fn(async (input: RequestInfo | URL) => {
        const url = new URL(String(input), "https://app.example");
        if (url.pathname === "/api/v1/trail") return Response.json({ items: records, totalPages: 1 });
        return new Response(`Photo ${url.pathname}`, { headers: { "Content-Type": "image/jpeg" } });
    });
    vi.stubGlobal("fetch", request);
    await interact(format, true, async () => {
        const zip = await readDownload();
        const files = Object.values(zip.files).filter((file) => !file.dir);
        expect(files).toHaveLength(12);
        expect(new Set(files.map((file) => file.name.normalize("NFKC").toUpperCase())).size).toBe(12);
        for (const file of files) {
            expect(file.unsafeOriginalName).toBe(file.name);
            expect(file.name).not.toMatch(/[<>:"\\|?*]/);
            for (const segment of file.name.split("/")) {
                expect(segment).not.toMatch(/^[ .]|[ .]$|^(?:CON|NUL|AUX|PRN|COM[0-9]|LPT[0-9])(?:\.|$)/i);
                expect(new TextEncoder().encode(segment).length).toBeLessThanOrEqual(128);
            }
        }
        for (const [index, record] of records.entries()) {
            const n = index + 1;
            const dir = files.map((file) => file.name.split("/")[0]).find((entry) => entry.includes(record.id))!;
            expect(dir).toMatch(/CON.*Ridge/);
            const entries = files.filter((file) => file.name.startsWith(`${dir}/`));
            const track = await entries.find((file) => file.name.endsWith(`.${format}`))!.async("string");
            if (format === "gpx") {
                expect(track).toContain(`Original track ${n}`);
                expect(track).toContain(`<trkpt lat="${46 + n}" lon="8"`);
            } else {
                expect(JSON.parse(track).features[0]).toMatchObject({ geometry: { coordinates: [[8, 46 + n], [9, 49]] } });
            }
            expect(await entries.find((file) => file.name.endsWith(".csv"))!.async("string")).toBe(`2026-11-0${n},Summit ${n}\n`);
            const contents = await Promise.all(entries.filter((file) => /\.jpg$/i.test(file.name)).map((file) => file.async("string")));
            expect(contents).toEqual(record.photos.map((url) => `Photo ${url}`));
        }
        expect(show_toast).not.toHaveBeenCalled();
    });
});

it.each(["en", "de"])("never saves an earlier page when a later inventory is unknown (%s)", async (language) => {
    locale.set(language);
    vi.spyOn(console, "error").mockImplementation(() => {});
    vi.mocked(fetchGPX).mockResolvedValue("");
    const records = Array.from({ length: 100 }, (_, index) => ({
        id: String(index).padStart(15, "0"), name: `Trail ${index}`, photos: [],
        expand: { waypoints_via_trail: [], summit_logs_via_trail: [] },
    }));
    const request = vi.fn(async (input: RequestInfo | URL) => {
        const query = new URL(String(input), "https://app.example").searchParams;
        expect(query.get("export")).toBe("owned");
        expect(query.get("photos")).toBe("true");
        return query.get("page") === "1"
            ? Response.json({ items: records, totalPages: 2 })
            : Response.json({ message: "asset_inventory_unavailable" }, { status: 503 });
    });
    vi.stubGlobal("fetch", request);
    await interact("gpx", true, async () => {
        await vi.waitFor(() => expect(show_toast).toHaveBeenCalledWith(expect.objectContaining({
            type: "error",
            text: expect.stringMatching(language === "en" ? /Try again or export without photos/ : /Versuche es erneut oder exportiere ohne Fotos/),
        })));
        expect(fetchGPX).toHaveBeenCalledTimes(100);
        expect(request).toHaveBeenCalledTimes(2);
        expect(saveAs).not.toHaveBeenCalled();
    });
});

it("keeps the archive and identifies each failed photo even for equal trail names or filenames", async () => {
    vi.mocked(fetchGPX).mockResolvedValue("");
    const good = "/api/v1/files/assets/asset0000000001/photo.jpg";
    const copy = "/api/v1/assets/asset0000000004/file";
    const records = [1, 2].map((n) => ({
        id: `trail000000000${n}`, name: "High\nRidge\u2028view",
        photos: n === 1
            ? [good, "/api/v1/files/assets/asset0000000002/photo.jpg", "/api/v1/files/assets/asset0000000003/unsafe%0D%0A\u2029.jpg", copy]
            : ["/api/v1/files/assets/asset0000000005/photo.jpg"],
        expand: { waypoints_via_trail: [] },
    }));
    const request = vi.fn(async (input: RequestInfo | URL) => String(input).startsWith("/api/v1/trail?")
        ? Response.json({ items: records, totalPages: 1 })
        : String(input) === good ? new Response("original", { headers: { "Content-Type": "image/jpeg" } }) : new Response("", { status: 404 }));
    vi.stubGlobal("fetch", request);
    await interact("gpx", true, async () => {
        const zip = await readDownload();
        const first = "High_Ridge_view [trail0000000001]";
        const second = "High_Ridge_view [trail0000000002]";
        expect(zip.file(`${first}/High_Ridge_view.gpx`)).not.toBeNull();
        expect(zip.file(`${second}/High_Ridge_view.gpx`)).not.toBeNull();
        const photos = Object.values(zip.files).filter((file) => file.name.endsWith("/photo.jpg"));
        expect(photos).toHaveLength(1);
        expect(await photos[0].async("string")).toBe("original");
        expect(await zip.file("missing-photos.txt")!.async("string")).toBe(
            `${first}: #2 [asset0000000002], source filename: photo.jpg\n` +
            `${first}: #3 [asset0000000003], source filename: unsafe___.jpg\n` +
            `${first}: #4 [asset0000000004]\n` +
            `${second}: #1 [asset0000000005], source filename: photo.jpg\n`,
        );
        expect(request).toHaveBeenCalledWith(copy);
        expect(show_toast).toHaveBeenCalledWith(expect.objectContaining({
            type: "warning", text: expect.stringContaining("4 photos were skipped"),
        }), 10000);
    });
});

it("escapes delimiters and multiline text, and writes formula-like summit cells as literal text", async () => {
    vi.mocked(fetchGPX).mockResolvedValue("");
    const record = {
        id: "trail0000000001", name: "Ridge",
        expand: {
            waypoints_via_trail: [],
            summit_logs_via_trail: [
                { date: "2026-11-01", text: 'View, wind and "snow"\r\nAt the top' },
                { date: "2026-11-02", text: "\t＝1+2" },
                { date: "2026-11-03", text: '@note "quoted"' },
            ],
        },
    };
    vi.stubGlobal("fetch", async (input: RequestInfo | URL) =>
        String(input).startsWith("/api/v1/trail?") ? Response.json({ items: [record], totalPages: 1 }) : new Response("", { status: 404 }));
    await interact("gpx", false, async () => {
        const zip = await readDownload();
        const csv = Object.values(zip.files).find((file) => file.name.endsWith(".csv"))!;
        expect(await csv.async("string")).toBe(
            '2026-11-01,"View, wind and ""snow""\r\nAt the top"\n' +
            '2026-11-02,"\'\t＝1+2"\n' +
            '2026-11-03,"\'@note ""quoted"""\n',
        );
    });
});
