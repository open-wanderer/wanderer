import { expect, test, type Page } from "@playwright/test";
import { readFile } from "node:fs/promises";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import JSZip from "jszip";
import { buildTrailModalFixture } from "./trail-modal-fixture";

const root = new URL("../../../", import.meta.url);
const origin = "http://single-export-fixture.test";
const originId = "trail0000000001";
const storedId = "cache0000000001";
const share = "a".repeat(32);
const gpx = '<gpx version="1.1"><trk><trkseg><trkpt lat="47" lon="8"/><trkpt lat="48" lon="9"/></trkseg></trk></gpx>';
const detail = {
    id: storedId, name: "Ridge", collectionId: "trails", gpx: "track.gpx",
    expand: {
        waypoints_via_trail: [{ lat: 47.5, lon: 8.5, name: "Pass" }],
        summit_logs_via_trail: [{ date: "2026-11-02", text: "Snow" }, { date: "2026-11-01", text: "Sun" }],
    },
};
const preview = {
    ...detail, id: originId, iri: `https://remote.example/api/v1/trail/${originId}`,
    expand: { ...detail.expand, author: { preferred_username: "walker" }, gpx_data: gpx },
};
const linked = "/api/v1/assets/asset0000000001/file";
const filelessCopy = "/api/v1/assets/asset0000000002/file";
const missingCopy = "/api/v1/files/assets/asset0000000003/missing.jpg";
const image = Buffer.from([0xff, 0xd8, 0xff, 0xd9]);

let bundle: string;
test.beforeAll(async () => {
    const trailStore = new URL("src/lib/stores/trail_store.ts", root);
    const i18n = createRequire(import.meta.url).resolve("svelte-i18n");
    bundle = await buildTrailModalFixture(false, `
        <script>
            import Dropdown from '#lib/components/trail/trail_dropdown.svelte';
            import { trail } from '#lib/stores/trail_store.ts';
            import { get } from 'svelte/store';
            import { addMessages, init } from 'svelte-i18n';
            import en from '#lib/i18n/locales/en.json';
            import de from '#lib/i18n/locales/de.json';
            addMessages('en', en);
            addMessages('de', de);
            init({ fallbackLocale: 'en', initialLocale: new URL(location.href).searchParams.get('lang') });
            const preview = ${JSON.stringify(preview)};
            trail.set(preview);
            window.displayedTrailId = () => get(trail).id;
        </script>
        <Dropdown mode="overview" trails={new Set([preview])} showMergeDialog={false} />
    `, {
        [fileURLToPath(trailStore)]: await readFile(trailStore, "utf8"),
        "\0fixture:i18n": `export * from ${JSON.stringify(i18n)};`,
    });
});

async function boot(page: Page, state: "empty" | "partial" | "unavailable" | "unconfirmed" | "invalid", lang = "en") {
    const reads: URL[] = [];
    const downloads: string[] = [];
    page.on("download", (download) => downloads.push(download.suggestedFilename()));
    await page.route("**/*", async (route) => {
        const url = new URL(route.request().url());
        if (url.origin !== origin) return route.abort();
        if (url.pathname === "/") return route.fulfill({ contentType: "text/html", body: "<!doctype html><body>" });
        reads.push(url);
        if (url.pathname === `/api/v1/trail/${originId}`) {
            if (url.searchParams.get("share") !== share) return route.fulfill({ status: 403 });
            // The ordinary view cannot distinguish an omitted gallery from
            // an empty one. Only the opt-in export read can certify it.
            if (url.searchParams.get("photoInventory") !== "export") return route.fulfill({ json: detail });
            if (state === "unavailable") return route.fulfill({ status: 503, json: { message: "asset_inventory_unavailable" } });
            if (state === "unconfirmed") return route.fulfill({ json: { ...detail, photos: [] } });
            const photos = state === "empty" ? [] : state === "invalid" ? undefined
                : [linked, filelessCopy, missingCopy].map((path) => `${path}?share=${share}`);
            return route.fulfill({ json: { ...detail, photos }, headers: { "X-Wanderer-Photo-Inventory": "complete" } });
        }
        if (url.pathname === `/api/v1/files/trails/${storedId}/track.gpx` && !url.searchParams.has("share")) {
            return route.fulfill({ contentType: "application/gpx+xml", body: gpx });
        }
        if (url.pathname === linked && url.searchParams.get("share") === share) {
            return route.fulfill({ contentType: "image/jpeg", body: image });
        }
        if (url.pathname === filelessCopy || url.pathname === missingCopy) return route.fulfill({ status: 404 });
        return route.abort();
    });
    await page.goto(`${origin}/?share=${share}&lang=${lang}`);
    await page.addScriptTag({ content: bundle });
    await page.getByRole("button", { name: "Open dropdown" }).click();
    await page.locator("li.menu-item").getByText(lang === "de" ? "Exportieren" : "Export", { exact: true }).click();
    const dialog = page.locator("dialog[open]");
    await expect(dialog).toBeVisible();
    return { dialog, reads, downloads };
}

const photosToggle = (page: Page) => page.locator('dialog[open] input[id$="-include-photos-checkbox"]');
const summitToggle = (page: Page) => page.locator('dialog[open] input[id$="-include-summit-log-checkbox"]');
const toasts = (page: Page) => page.evaluate(() => Reflect.get(window, "toasts") ?? []);

for (const state of ["empty", "partial"] as const) {
    test(`downloads a real ZIP with ${state} direct photos and preserves GPX and summit logs`, async ({ page }, info) => {
        const { dialog, reads } = await boot(page, state);
        await expect(photosToggle(page)).not.toBeChecked();
        await photosToggle(page).check();
        await summitToggle(page).check();
        const event = page.waitForEvent("download");
        await dialog.locator('button[name="save"]').click();
        const download = await event;
        expect(download.suggestedFilename()).toBe("Ridge.zip");
        const path = info.outputPath(`${state}.zip`);
        await download.saveAs(path);
        const zip = await JSZip.loadAsync(await readFile(path));
        const track = await zip.file("Ridge.gpx")!.async("string");
        expect(track).toContain('<trkpt lat="47" lon="8"');
        expect(track).toContain('<wpt lat="47.5" lon="8.5"');
        expect(await zip.file("Ridge - Summit Book.csv")!.async("string")).toBe("2026-11-01,Sun\n2026-11-02,Snow\n");
        expect(reads[0].searchParams.get("photoInventory")).toBe("export");
        expect(reads[0].searchParams.get("handle")).toBe("@walker@remote.example");
        expect(reads[0].searchParams.get("share")).toBe(share);
        expect(await page.evaluate(() => Reflect.get(window, "displayedTrailId")())).toBe(originId);
        const names = Object.values(zip.files).filter((entry) => !entry.dir).map(({ name }) => name);
        if (state === "empty") {
            expect(names).toEqual(["Ridge.gpx", "Ridge - Summit Book.csv"]);
            expect(reads).toHaveLength(2);
            expect(await toasts(page)).toEqual([]);
        } else {
            const photo = "Photos & Videos/asset0000000001.jpg";
            expect(names).toEqual(["Ridge.gpx", photo, "Ridge - Summit Book.csv", "missing-photos.txt"]);
            expect(await zip.file(photo)!.async("nodebuffer")).toEqual(image);
            expect(await zip.file("missing-photos.txt")!.async("string")).toBe("Ridge: asset0000000002.bin\nRidge: missing.jpg\n");
            expect(reads.slice(2).map((url) => `${url.pathname}${url.search}`)).toEqual(
                [linked, filelessCopy, missingCopy].map((path) => `${path}?share=${share}`),
            );
            await expect.poll(() => toasts(page)).toEqual([
                expect.objectContaining({ type: "warning", text: expect.stringContaining("2 photos were skipped") }),
            ]);
        }
    });
}

for (const [state, lang, explanation] of [
    ["unavailable", "en", "Try again or export without photos"],
    ["unconfirmed", "de", "Versuche es erneut oder exportiere ohne Fotos"],
    ["invalid", "en", "Try again or export without photos"],
] as const) {
    test(`shows a localized inventory error and downloads nothing when photos are ${state}`, async ({ page }) => {
        const { dialog, reads, downloads } = await boot(page, state, lang);
        await photosToggle(page).check();
        await dialog.locator('button[name="save"]').click();
        await expect.poll(async () => downloads.length + (await toasts(page)).length).toBeGreaterThan(0);
        expect(downloads).toEqual([]);
        expect(await toasts(page)).toEqual([
            expect.objectContaining({ type: "error", text: expect.stringContaining(explanation) }),
        ]);
        expect(reads).toHaveLength(1);
        expect(reads[0].searchParams.get("photoInventory")).toBe("export");
        await expect(page.locator("a[download]")).toHaveCount(0);
    });
}

test("summit-only export does not request photo inventory or binaries", async ({ page }, info) => {
    const { dialog, reads } = await boot(page, "unavailable");
    await expect(photosToggle(page)).not.toBeChecked();
    await summitToggle(page).check();
    const event = page.waitForEvent("download");
    await dialog.locator('button[name="save"]').click();
    const download = await event;
    expect(download.suggestedFilename()).toBe("Ridge.zip");
    const path = info.outputPath("summit-only.zip");
    await download.saveAs(path);
    const zip = await JSZip.loadAsync(await readFile(path));
    expect(Object.keys(zip.files)).toEqual(["Ridge.gpx", "Ridge - Summit Book.csv"]);
    expect(reads).toHaveLength(2);
    expect(reads[0].searchParams.has("photoInventory")).toBe(false);
    expect(await toasts(page)).toEqual([]);
});
