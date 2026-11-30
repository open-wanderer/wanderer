import { test, expect, type Page } from "@playwright/test";
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import JSZip from "jszip";
import { buildTrailModalFixture } from "./trail-modal-fixture";

const root = new URL("../../../", import.meta.url);
let bundle: string;
test.beforeAll(async () => {
    bundle = await buildTrailModalFixture(false, `
        <script>import Export from '/src/routes/settings/export/+page.svelte';</script>
        <Export />
    `, {
        [fileURLToPath(new URL("src/lib/stores/trail_store.ts", root))]: `
            export async function fetchGPX(trail) {
                if (!trail.gpx) return '';
                const response = await fetch('/api/v1/files/trails/' + trail.id + '/' + trail.gpx);
                if (!response.ok) throw new Error('GPX fixture did not load');
                return response.text();
            }
            export function trails_upload() { throw new Error('Unexpected upload'); }
            export function trails_show() { throw new Error('Unexpected fallback'); }
        `,
        [fileURLToPath(new URL("src/lib/stores/upload_store.svelte.ts", root))]: `
            export function processUploadQueue() {}
            export function enqueueUpload() {}
        `,
    });
});

const records = [1, 2].map((n) => ({
    id: `trail000000000${n}`, name: "../CON? / Ridge",
    gpx: "source.gpx", photos: [`/pictures/${n}/RIDGE.jpg`],
    expand: { waypoints_via_trail: [], summit_logs_via_trail: [{ date: `2026-11-0${n}`, text: `Summit ${n}` }] },
}));

async function boot(page: Page, failLater = false) {
    await page.route("**/*", async (route) => {
        const url = new URL(route.request().url());
        if (url.origin !== "http://export-fixture.test") return route.abort();
        if (url.pathname === "/") return route.fulfill({ contentType: "text/html", body: "<!doctype html><body>" });
        if (url.pathname === "/api/v1/trail") {
            if (!failLater) return route.fulfill({ json: { items: records, totalPages: 1 } });
            if (url.searchParams.get("page") === "2") return route.fulfill({ status: 503, json: { message: "asset_inventory_unavailable" } });
            const items = Array.from({ length: 100 }, (_, i) => ({ ...records[0], id: String(i).padStart(15, "0"), gpx: "", photos: [] }));
            return route.fulfill({ json: { items, totalPages: 2 } });
        }
        if (url.pathname.startsWith("/api/v1/files/")) {
            const latitude = url.pathname.includes(records[0].id) ? 47 : 48;
            return route.fulfill({ body: `<gpx version="1.1"><trk><trkseg><trkpt lat="${latitude}" lon="8"/><trkpt lat="49" lon="9"/></trkseg></trk></gpx>` });
        }
        if (url.pathname.startsWith("/pictures/")) return route.fulfill({ contentType: "image/jpeg", body: url.pathname });
        return route.abort();
    });
    await page.goto("http://export-fixture.test/");
    await page.addScriptTag({ content: bundle });
    await page.getByRole("button", { name: "export-all-trails" }).click();
    const dialog = page.locator("dialog[open]");
    await dialog.locator('input[type="checkbox"]').nth(0).check();
    await dialog.locator('input[type="checkbox"]').nth(1).check();
    return dialog;
}

for (const format of ["gpx", "json"]) {
    test(`downloads both same-named trails with their own ${format}, CSV and photo`, async ({ page }, info) => {
        const dialog = await boot(page);
        await dialog.locator("select").selectOption(format);
        const event = page.waitForEvent("download");
        await dialog.locator('button[name="save"]').click();
        const download = await event;
        const path = info.outputPath(`owned-${format}.zip`);
        await download.saveAs(path);
        const zip = await JSZip.loadAsync(await readFile(path));
        const entries = Object.values(zip.files).filter((file) => !file.dir);
        expect(entries).toHaveLength(6);
        for (const [i, record] of records.entries()) {
            const owned = entries.filter((entry) => entry.name.split("/")[0].includes(record.id));
            expect(owned).toHaveLength(3);
            expect(owned.every((entry) => entry.name === entry.unsafeOriginalName && !/[<>:"\\|?*]/.test(entry.name))).toBe(true);
            const text = await owned.find((entry) => entry.name.endsWith(`.${format}`))!.async("string");
            if (format === "gpx") expect(text).toContain(`<trkpt lat="${47 + i}" lon="8"`);
            else expect(JSON.parse(text).features[0].geometry.coordinates[0]).toEqual([8, 47 + i]);
            expect(await owned.find((entry) => entry.name.endsWith(".csv"))!.async("string")).toBe(`2026-11-0${i + 1},Summit ${i + 1}\n`);
            expect(await owned.find((entry) => entry.name.endsWith(".jpg"))!.async("string")).toBe(record.photos[0]);
        }
    });
}

test("shows an inventory error and starts no download when a later page fails", async ({ page }) => {
    const dialog = await boot(page, true);
    await dialog.locator('button[name="save"]').click();
    await expect.poll(() => page.evaluate(() => Reflect.get(window, "toasts"))).toEqual([
        expect.objectContaining({ type: "error", text: "error-exporting-photo-inventory" }),
    ]);
    await expect(page.locator("a[download]")).toHaveCount(0);
});
