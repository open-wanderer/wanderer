import { expect, test as base, type Page, type TestInfo } from "@playwright/test";
import type { Map as MapLibreMap } from "maplibre-gl";
import { readFile, writeFile } from "node:fs/promises";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { createServer as createViteServer, type ViteDevServer } from "vite";

const trailId = "printfixture000";
const points = Array.from({ length: 121 }, (_, i) => [
    9.7 + 0.05 * Math.sin(i / 9), 46.5 + 0.0075 * i,
]);
const gpx = `<gpx version="1.1" creator="print-fixture" xmlns="http://www.topografix.com/GPX/1/1">
    <trk><name>Print fixture</name><trkseg>${points.map(([lon, lat], i) =>
        `<trkpt lat="${lat}" lon="${lon}"><ele>${600 + i}</ele></trkpt>`).join("")}</trkseg></trk></gpx>`;
// MVT with a tile-filling polygon in the "land" layer (extent 4096).
const vectorTile = Buffer.from("GiF4AgoEbGFuZCiAIBIUEgAYAyIOCQAAGoBAAACAQP8/AA8=", "base64");
const vectorColor = [92, 168, 211, 255];
const rasterColor = [220, 195, 115, 255];

type Frame = { width: number; height: number; number: number };
type Capture = {
    image: string;
    frame: Frame;
    buffer: number[];
    viewport: number[];
    camera: number[];
    point: number[];
    colors: number[][];
};
type ContextLossTrace = {
    requested?: { width: number; drawingBuffer: number[]; beforeEvent: boolean };
    delivered?: { ratio: number; cap: number[] };
    restored?: boolean;
};

declare global {
    interface Window {
        printMapFixture: {
            map: MapLibreMap;
            frame: Frame;
            captures: Capture[];
            canvasLimit?: [number, number];
            failEncoding: boolean;
            contextLoss?: ContextLossTrace;
        };
    }
}

const test = base.extend({
    launchOptions: async ({ launchOptions }, use) => {
        await use({
            ...launchOptions,
            args: [...(launchOptions.args ?? []), "--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"],
        });
    },
});
test.use({ locale: "en-US", viewport: { width: 1600, height: 1400 } });
test.setTimeout(90_000);

let backend: Server;
let vite: ViteDevServer;
let url: string;
const previousEnv: Record<string, string | undefined> = {};
const listen = (server: Server) => new Promise<number>((resolve) => {
    server.listen(0, "127.0.0.1", () => resolve((server.address() as AddressInfo).port));
});
const close = (server: Server) => new Promise<void>((resolve) => server.close(() => resolve()));

test.beforeAll(async () => {
    backend = createServer((req, res) => {
        const path = new URL(req.url!, "http://127.0.0.1").pathname;
        const json = (value: object) => res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(value));
        if (path === "/search/token") return json({ token: "print-fixture-token" });
        if (path === `/remote/trail/${trailId}`) return json({
            id: trailId, name: "Print fixture", author: "testauthor", public: true,
            collectionId: "trails", collectionName: "trails", photos: [],
            distance: 100000, duration: 10000, elevation_gain: 600, elevation_loss: 40,
            bounding_box_diagonal: 100000, location: "Alpine fixture", gpx: "fixture.gpx",
            expand: { waypoints_via_trail: [{ id: "print-waypoint", name: "Waypoint", lon: 9.7, lat: 47, icon: "circle" }] },
        });
        if (path === `/api/files/trails/${trailId}/fixture.gpx`) {
            return res.writeHead(200, { "content-type": "application/gpx+xml" }).end(gpx);
        }
        res.writeHead(404).end();
    });
    const backendUrl = `http://127.0.0.1:${await listen(backend)}`;
    const socket = createServer();
    const port = await listen(socket);
    await close(socket);
    url = `http://127.0.0.1:${port}`;
    for (const [key, value] of Object.entries({
        ORIGIN: url, MEILI_URL: backendUrl, PUBLIC_POCKETBASE_URL: backendUrl,
        PUBLIC_PRIVATE_INSTANCE: "false", PUBLIC_DISABLE_SIGNUP: "false",
    })) {
        previousEnv[key] = process.env[key];
        process.env[key] = value;
    }
    vite = await createViteServer({
        server: { host: "127.0.0.1", port, strictPort: true, hmr: false },
        plugins: [{
            name: "print-map-fixture",
            enforce: "pre",
            transform(code, path, options) {
                if (options?.ssr || !path.endsWith("/map_with_elevation_maplibre.svelte")) return;
                const line = "map = new M.Map(finalMapOptions);";
                if (!code.includes(line)) throw new Error("Could not instrument print preview");
                return code.replace(line, `
                    const fixture = window.printMapFixture;
                    if (fixture.canvasLimit) finalMapOptions.maxCanvasSize = fixture.canvasLimit;
                    ${line}
                    fixture.map = map;
                    map.on("render", () => {
                        const canvas = fixture.map.getCanvas();
                        fixture.frame = { width: canvas.width, height: canvas.height, number: fixture.frame.number + 1 };
                    });
                `);
            },
        }],
    });
    await vite.listen();
});

test.afterAll(async () => {
    await vite?.close();
    if (backend) await close(backend);
    for (const [key, value] of Object.entries(previousEnv)) {
        if (value === undefined) delete process.env[key];
        else process.env[key] = value;
    }
});

async function openPrintPreview(page: Page, raster: boolean, canvasLimit?: [number, number]) {
    const tilePaths: string[] = [];
    const tile = raster ? Buffer.from(await page.evaluate((color) => {
        const canvas = document.createElement("canvas");
        canvas.width = canvas.height = 256;
        const context = canvas.getContext("2d")!;
        context.fillStyle = `rgb(${color.slice(0, 3).join(",")})`;
        context.fillRect(0, 0, canvas.width, canvas.height);
        return canvas.toDataURL("image/png").split(",")[1];
    }, rasterColor), "base64") : undefined;
    await page.route("**/*", async (route) => {
        const request = new URL(route.request().url());
        const path = request.pathname;
        if (path.startsWith("/fixture-glyphs/") || (request.hostname === "tiles.openfreemap.org" && path.endsWith(".pbf"))) {
            return route.fulfill({ body: Buffer.alloc(0), contentType: "application/x-protobuf" });
        }
        if (request.origin !== url) return route.abort();
        if (path === "/styles/ofm.json") return route.fulfill({ json: {
            version: 8,
            glyphs: `${url}/fixture-glyphs/{fontstack}/{range}.pbf`,
            sources: { base: raster
                ? { type: "raster", tiles: [`${url}/fixture-tiles/{z}/{x}/{y}{ratio}.png`], tileSize: 256 }
                : { type: "vector", tiles: [`${url}/fixture-tiles/{z}/{x}/{y}.mvt`] } },
            layers: [raster ? { id: "fixture-base", type: "raster", source: "base" }
                : { id: "fixture-base", type: "fill", source: "base", "source-layer": "land", paint: { "fill-color": "#5ca8d3" } }],
        } });
        if (path.startsWith("/fixture-tiles/")) {
            tilePaths.push(path);
            if (path.endsWith(".mvt")) return route.fulfill({ contentType: "application/x-protobuf", body: vectorTile });
            return route.fulfill({ contentType: "image/png", body: tile });
        }
        return route.continue();
    });
    await page.addInitScript((limit) => {
        window.printMapFixture = {
            map: undefined!, captures: [], frame: { width: 0, height: 0, number: 0 },
            canvasLimit: limit, failEncoding: false,
        };
        const toDataURL = HTMLCanvasElement.prototype.toDataURL;
        HTMLCanvasElement.prototype.toDataURL = function (...args) {
            const fixture = window.printMapFixture;
            const map = fixture.map;
            if (this !== map?.getCanvas()) return toDataURL.apply(this, args);
            if (fixture.failEncoding) return "data:,";
            const image = toDataURL.apply(this, args);
            const gl = this.getContext("webgl2")!;
            const container = map.getContainer();
            const probe = document.createElement("canvas");
            probe.width = probe.height = 1;
            const context = probe.getContext("2d")!;
            const colors = [[0.12, 0.17], [0.26, 0.71], [0.83, 0.61]].map(([x, y]) => {
                context.clearRect(0, 0, 1, 1);
                context.drawImage(this, Math.floor(x * this.width), Math.floor(y * this.height), 1, 1, 0, 0, 1, 1);
                return [...context.getImageData(0, 0, 1, 1).data];
            });
            const point = map.project([9.7, 47]);
            fixture.captures.push({
                image, colors, point: [point.x, point.y],
                frame: fixture.frame, buffer: [gl.drawingBufferWidth, gl.drawingBufferHeight],
                viewport: [container.clientWidth, container.clientHeight],
                camera: [...map.getCenter().toArray(), map.getZoom(), map.getBearing(), map.getPitch()],
            });
            return image;
        };
    }, canvasLimit);
    const response = await page.goto(`${url}/map/trail/local/${trailId}/print`);
    expect(response?.ok()).toBe(true);
    await page.waitForFunction((id) => {
        const map = window.printMapFixture.map;
        return map?.getLayer(id) && map.getLayer("fixture-base") && map.loaded() &&
            document.querySelector("svg#ruler rect") &&
            (document.getElementById("qrcode") as HTMLImageElement).naturalWidth &&
            (document.getElementById("elevation-profile-chart") as HTMLCanvasElement)?.width;
    }, trailId, { timeout: 30_000 });
    await page.evaluate(async () => {
        // The existing PDF footer code reads this asset from the browser cache.
        const logo = new Image();
        logo.src = "/imgs/logo_text_dark.png";
        await logo.decode();
    });
    return tilePaths;
}

function preview(page: Page) {
    return page.evaluate(() => {
        const { map, frame } = window.printMapFixture;
        const { clientWidth, clientHeight } = map.getContainer();
        const { width, height } = map.getCanvas();
        const point = map.project([9.7, 47]);
        return {
            width, height, frame: frame.number, ratio: map.getPixelRatio(),
            viewport: [clientWidth, clientHeight], point: [point.x, point.y],
            camera: [...map.getCenter().toArray(), map.getZoom(), map.getBearing(), map.getPitch()],
            style: map.getLayer("fixture-base")?.type,
            paperWidth: document.querySelector("#paper")!.getBoundingClientRect().width,
            scale: document.querySelector("#ruler + span")!.textContent,
            ruler: [...document.querySelectorAll("#ruler rect")].map((rect) => rect.getBoundingClientRect().width),
        };
    });
}

async function print(
    page: Page, info: TestInfo, name: string, widthMm: number, heightMm: number, pixels: number,
    changes: string[] = [], waitForPreview?: () => Promise<void>,
) {
    const pending = page.waitForEvent("download");
    await page.evaluate((options) => {
        for (const value of options) {
            const select = document.querySelector<HTMLSelectElement>(`.print-details select:has(option[value="${value}"])`)!;
            select.value = value;
            select.dispatchEvent(new Event("change", { bubbles: true }));
        }
        // Same task as the layout change; a second request must be ignored.
        const button = document.querySelector<HTMLButtonElement>(".print-details button")!;
        button.click();
        button.click();
    }, changes);
    const download = await pending;
    const pdfPath = info.outputPath(`${name}.pdf`);
    await download.saveAs(pdfPath);
    const capture = await page.evaluate(() => window.printMapFixture.captures.at(-1)!);
    await writeFile(info.outputPath(`${name}-map.png`), Buffer.from(capture.image.split(",")[1], "base64"));
    await waitForPreview?.();
    const after = await preview(page);
    await writeFile(info.outputPath(`${name}-preview.json`), JSON.stringify(after, undefined, 2));
    expect(capture.viewport).toEqual(after.viewport);
    expect(capture.point).toEqual(after.point);
    expect(capture.camera).toEqual(after.camera);
    expect(capture.frame.width).toBe(pixels);
    expect(capture.buffer).toEqual([pixels, capture.frame.height]);
    expect(after.ratio).toBe(1);
    expect([after.width, after.height]).toEqual(after.viewport);

    // Inspect the actual PDF XObject and placement, not only the source canvas.
    const pdf = await readFile(pdfPath, "latin1");
    const [, width, height] = pdf.match(/\/Subtype \/Image\s+\/Width (\d+)\s+\/Height (\d+)/)!;
    expect([+width, +height]).toEqual([pixels, capture.frame.height]);
    const [, mediaWidth, mediaHeight] = pdf.match(/\/MediaBox \[0 0 ([\d.]+) ([\d.]+)\]/)!;
    const [, mapWidth, mapHeight, x, y] = pdf.match(/\n([\d.]+) 0 0 ([\d.]+) ([\d.]+) ([-\d.]+) cm\n\/I0 Do\n/)!;
    const mm = (pts: number) => pts * 25.4 / 72;
    expect(mm(+mediaWidth)).toBeCloseTo(widthMm, 4);
    expect(mm(+mediaHeight)).toBeCloseTo(heightMm, 4);
    expect(mm(+x)).toBeCloseTo(8, 4);
    expect(mm(+mediaHeight - +y - +mapHeight)).toBeCloseTo(8, 4);
    expect(mm(+mapWidth)).toBeCloseTo(widthMm - 16, 4);
    expect(+mapHeight / +mapWidth).toBeCloseTo(after.height / after.width, 6);
    const ruler = [...pdf.matchAll(/^[-\d.]+ [-\d.]+ ([\d.]+) (-[\d.]+) re$/gm)]
        .filter((m) => Math.abs(mm(+m[2]) + 2) < 1e-5).map((m) => +m[1]);
    expect(ruler.length).toBeGreaterThan(0);
    expect(ruler).toHaveLength(after.ruler.length);
    ruler.forEach((width, i) => expect(width).toBeCloseTo(after.ruler[i] / after.paperWidth * +mediaWidth, 5));
    return { capture, after, bytes: pdf.length };
}

for (const raster of [false, true]) {
    test(`prints the current ${raster ? "raster" : "vector"} map natively in both orientations`, async ({ page }, info) => {
        const tilePaths = await openPrintPreview(page, raster);
        const initial = await preview(page);
        const box = (await page.locator(".maplibregl-canvas").boundingBox())!;
        const x = box.x + box.width / 2;
        const y = box.y + box.height / 2;
        await page.mouse.move(x, y);
        await page.mouse.wheel(0, -120);
        await expect.poll(async () => (await preview(page)).camera[2]).toBeGreaterThan(initial.camera[2]);
        await page.mouse.move(x, y);
        await page.mouse.down();
        await page.mouse.move(x + 70, y + 35, { steps: 5 });
        await page.mouse.up();
        await page.waitForFunction(() => window.printMapFixture.map.loaded() && !window.printMapFixture.map.isMoving());
        const manual = await preview(page);
        expect(manual.camera.slice(0, 2)).not.toEqual(initial.camera.slice(0, 2));
        expect(manual.scale).not.toEqual(initial.scale);
        let downloads = 0;
        page.on("download", () => { downloads++; });

        const portrait = raster
            ? await print(page, info, "letter-portrait", 215.9, 279.4, 2361, ["letter"])
            : await print(page, info, "a4-portrait", 210, 297, 2291);
        const landscape = raster
            ? await print(page, info, "letter-landscape", 279.4, 215.9, 3111, ["landscape"])
            : await print(page, info, "a4-landscape", 297, 210, 3319, ["landscape"]);
        expect(downloads).toBe(2);
        for (const result of [portrait, landscape]) {
            expect(result.after.camera).toEqual(manual.camera);
            expect(result.after.style).toBe(raster ? "raster" : "fill");
            expect(result.capture.colors).toContainEqual(raster ? rasterColor : vectorColor);
            expect(result.capture.frame.number).toBeGreaterThan(manual.frame);
        }
        expect(landscape.after.viewport[0]).toBeGreaterThan(portrait.after.viewport[0]);
        expect(landscape.after.viewport[1]).toBeLessThan(portrait.after.viewport[1]);
        if (!raster) expect(portrait.after.scale).toBe(manual.scale);
        expect(tilePaths.some((path) => path.endsWith(raster ? ".png" : ".mvt"))).toBe(true);
    });
}

test("reuses loaded raster tiles at the render deadline and on the next native export", async ({ page }, info) => {
    const tilePaths = await openPrintPreview(page, true);
    const before = await preview(page);
    const initialTilePaths = tilePaths.slice();
    // These tiles advertise {ratio}, so a forced reload at the print DPR
    // would request new @2x URLs despite the layout and camera being unchanged.
    expect(initialTilePaths.length).toBeGreaterThan(0);
    expect(initialTilePaths.every((path) => /\/\d+\.png$/.test(path))).toBe(true);

    await page.evaluate(() => {
        const { map } = window.printMapFixture;
        const previewRatio = map.getPixelRatio();
        // Exercise a real continuously repainting MapLibre render: the
        // high-resolution frame is painted but never reaches idle.
        function keepPrintFrameActive() {
            if (map.getPixelRatio() > previewRatio) {
                map.repaint = true;
            } else if (map.repaint) {
                map.repaint = false;
                map.off("resize", keepPrintFrameActive);
            }
        }
        map.on("resize", keepPrintFrameActive);
    });

    const fallback = await test.step("uses the settled preview within the deadline", async () => {
        const printing = print(page, info, "raster-deadline-fallback", 210, 297, before.width);
        await page.waitForFunction(() => window.printMapFixture.frame.width === 2291 && window.printMapFixture.map.repaint);
        await expect(page.getByRole("combobox", { name: "Map resolution" })).toBeDisabled();
        return printing;
    }, { timeout: 10_000 });
    expect(fallback.capture.colors).toContainEqual(rasterColor);
    expect(fallback.capture.camera).toEqual(before.camera);
    expect(tilePaths).toEqual(initialTilePaths);

    const { capture } = await print(page, info, "raster-after-deadline", 210, 297, 2291);
    expect(capture.colors).toContainEqual(rasterColor);
    expect(capture.camera).toEqual(before.camera);
    await page.waitForFunction((width) => {
        const { map, frame } = window.printMapFixture;
        return map.loaded() && !map.repaint && frame.width === width;
    }, before.width);
    expect(tilePaths).toEqual(initialTilePaths);
});

test("restores the original preview after WebGL loss before MapLibre's loss event", async ({ page }, info) => {
    await openPrintPreview(page, false);
    // Isolate the canvas limit from the graticule's separate style-load behavior.
    await page.locator('.print-details select:has(option[value="off"])').selectOption("off");
    await page.waitForFunction(() => {
        const { map } = window.printMapFixture;
        return map.loaded() && !map.getStyle().layers.some((layer) => layer.id.startsWith("graticule-"));
    });
    const before = await preview(page);
    await page.evaluate((previewWidth) => {
        const fixture = window.printMapFixture;
        const { map } = fixture;
        const canvas = map.getCanvas();
        const gl = canvas.getContext("webgl2")!;
        const extension = gl.getExtension("WEBGL_lose_context");
        if (!extension) throw new Error("WEBGL_lose_context is required for this regression");
        const trace: ContextLossTrace = fixture.contextLoss = {};

        map.once("webglcontextlost", () => {
            trace.delivered = { ratio: map.getPixelRatio(), cap: [...map._maxCanvasSize] };
            // Restore only after MapLibre has handled and cancelled the DOM event.
            setTimeout(() => extension.restoreContext(), 0);
        });
        map.once("webglcontextrestored", () => { trace.restored = true; });
        function loseOnPrintFrame() {
            const width = canvas.width;
            if (width <= previewWidth) return;
            map.off("idle", loseOnPrintFrame);
            extension!.loseContext();
            trace.requested = {
                width,
                drawingBuffer: [gl.drawingBufferWidth, gl.drawingBufferHeight],
                beforeEvent: gl.isContextLost() && trace.delivered === undefined,
            };
        }
        map.on("idle", loseOnPrintFrame);
    }, before.width);

    const fallback = await print(page, info, "webgl-loss-fallback", 210, 297, before.width, [], async () => {
        await page.waitForFunction(() => {
            const { map, contextLoss } = window.printMapFixture;
            return contextLoss?.restored && map.loaded();
        }, undefined, { timeout: 10_000 });
        const trace = await page.evaluate(() => window.printMapFixture.contextLoss);
        const restored = await preview(page);
        await writeFile(info.outputPath("context-loss-trace.json"), JSON.stringify({ trace, before, restored }, undefined, 2));
        expect(trace).toMatchObject({
            requested: { width: 2291, drawingBuffer: [0, 0], beforeEvent: true },
            delivered: { ratio: before.ratio },
            restored: true,
        });
        expect([restored.width, restored.height, restored.ratio]).toEqual([before.width, before.height, before.ratio]);
    });
    expect(fallback.capture.colors).toContainEqual(vectorColor);
    const { capture } = await print(page, info, "webgl-loss-recovered", 210, 297, 2291);
    expect(capture.camera).toEqual(before.camera);
    expect(capture.colors).toContainEqual(vectorColor);
});

test("exports compact and print quality PDFs from the same map view", async ({ page }, info) => {
    await openPrintPreview(page, false);
    const resolution = page.getByRole("combobox", { name: "Map resolution" });
    await expect(resolution).toHaveAttribute("id", "print-map-resolution");
    await expect(resolution).toHaveAttribute("name", "print-map-resolution");
    await expect(resolution.locator("option")).toHaveText(["Print quality (300 ppi)", "Compact (150 ppi)"]);
    await expect(resolution).toHaveValue("print-quality");

    const quality = await print(page, info, "a4-landscape-quality", 297, 210, 3319, ["landscape"]);
    await expect(resolution).toBeEnabled();
    await resolution.selectOption("compact");
    const selected = await preview(page);
    expect(selected).toEqual({ ...quality.after, frame: selected.frame });

    const compact = await print(page, info, "a4-landscape-compact", 297, 210, 1659);
    expect(compact.after).toEqual({ ...quality.after, frame: compact.after.frame });
    expect(compact.capture.frame.number).toBeGreaterThan(quality.capture.frame.number);
    for (const result of [quality, compact]) expect(result.capture.colors).toContainEqual(vectorColor);
    expect(compact.bytes).toBeLessThan(quality.bytes);

    await page.reload();
    await page.waitForFunction(() => Boolean(window.printMapFixture.map));
    await expect(resolution).toHaveValue("print-quality");
});

for (const { locale, printLabel, resolutionLabel, options } of [
    { locale: "de-DE", printLabel: "Drucken!", resolutionLabel: "Kartenauflösung",
        options: ["Druckqualität (300 ppi)", "Kompakt (150 ppi)"] },
    { locale: "fr-FR", printLabel: "Imprimer!", resolutionLabel: "Map resolution",
        options: ["Print quality (300 ppi)", "Compact (150 ppi)"] },
]) {
    test.describe(locale, () => {
        test.use({ locale });
        test("labels the map resolution using the active locale or English fallback", async ({ page }) => {
            await openPrintPreview(page, false);
            await expect(page.getByRole("button", { name: printLabel })).toBeVisible();
            const resolution = page.getByRole("combobox", { name: resolutionLabel });
            await expect(resolution.locator("option")).toHaveText(options);
        });
    });
}

test("uses the native canvas limit and recovers after a failed export", async ({ page }, info) => {
    await openPrintPreview(page, false, [1600, 4096]);
    await page.evaluate(() => { window.printMapFixture.failEncoding = true; });
    await page.locator(".print-details button").click();
    await expect(page.getByText("Error printing map")).toBeVisible();
    expect((await preview(page)).ratio).toBe(1);
    await expect(page.locator(".print-details button")).toBeEnabled();
    await page.evaluate(() => { window.printMapFixture.failEncoding = false; });
    const { capture } = await print(page, info, "limited-landscape", 297, 210, 1600, ["landscape"]);
    expect(capture.colors).toContainEqual(vectorColor);
});
