import type { Locator } from '@playwright/test';
import { readFile } from 'node:fs/promises';
import { expect, test as base, type Page } from '../../fixtures';

const handle = '@Test'; // Shared Playwright account.
const gpx = `<?xml version="1.0"?><gpx version="1.1" creator="fixture" xmlns="http://www.topografix.com/GPX/1/1">
    <trk><trkseg>${Array.from({ length: 6 }, (_, i) =>
        `<trkpt lat="${47 + i * 0.001}" lon="11"><ele>${500 + i * 10}</ele></trkpt>`).join('')}</trkseg></trk>
</gpx>`;
// Solid #dae5df tile. Sample its color to wait for the raster to actually paint.
const tile = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGO49fQ+AAU7Ap8mN9tNAAAAAElFTkSuQmCC', 'base64');
const raster = [218, 229, 223, 255];

const printButton = (page: Page) => page.getByRole('button', { name: 'Print!', exact: true });

function preview(canvas: Locator) {
    return canvas.evaluate((el: HTMLCanvasElement) => {
        const gl = el.getContext('webgl2')!;
        const width = gl.drawingBufferWidth;
        const height = gl.drawingBufferHeight;
        const cssSize = [el.clientWidth, el.clientHeight];
        if (gl.isContextLost() || !width || !height) return { width, height, cssSize, color: [] };
        const probe = document.createElement('canvas');
        probe.width = probe.height = 1;
        const ctx = probe.getContext('2d')!;
        ctx.drawImage(el, Math.floor(width / 10), Math.floor(height / 2), 1, 1, 0, 0, 1, 1);
        return { width, height, cssSize, color: [...ctx.getImageData(0, 0, 1, 1).data] };
    });
}

const test = base.extend<{ printCanvas: Locator }>({
    printCanvas: async ({ page, baseURL }, use) => {
        const origin = new URL(baseURL!).origin;
        await page.route(url => url.origin !== origin, route => route.abort());
        await page.route('https://api.dicebear.com/**', route => route.fulfill({
            contentType: 'image/svg+xml', body: '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"/>',
        }));
        await page.route('**/styles/ofm.json', route => route.fulfill({ json: {
            version: 8,
            glyphs: `${origin}/print-fixture/glyphs/{fontstack}/{range}.pbf`,
            sources: { base: { type: 'raster', tiles: [`${origin}/print-fixture/tiles/{z}/{x}/{y}.png`], tileSize: 256 } },
            layers: [{ id: 'base', type: 'raster', source: 'base', paint: { 'raster-fade-duration': 0 } }],
        } }));
        await page.route('**/print-fixture/tiles/**', route => route.fulfill({ body: tile, contentType: 'image/png' }));
        await page.route('**/print-fixture/glyphs/**', route => route.fulfill({ body: Buffer.alloc(0) }));

        const profile = await page.request.get(`/api/v1/profile/${handle}`);
        expect(profile.ok(), await profile.text()).toBeTruthy();
        const { actor } = await profile.json();
        // Seed the recorded trail directly, without geocoding or routing it.
        const create = await page.request.put('/api/v1/trail/form', { multipart: {
            name: 'Print fixture', author: actor.id, public: 'false', lat: '47', lon: '11',
            location: 'Fixture ridge', distance: '556', duration: '300', elevation_gain: '50',
            gpx: { name: 'track.gpx', mimeType: 'application/gpx+xml', buffer: Buffer.from(gpx) },
        } });
        expect(create.ok(), await create.text()).toBeTruthy();
        const { id } = await create.json();
        try {
            await page.goto(`/map/trail/${handle}/${id}/print`);
            await expect(printButton(page)).toBeEnabled();
            await expect(page.locator('#elevation-profile-chart')).toBeVisible();
            await expect.poll(() => page.locator('#qrcode').evaluate((img: HTMLImageElement) => img.naturalWidth)).toBeGreaterThan(0);
            await page.evaluate(async () => {
                // The PDF footer reads this logo from the browser cache.
                const logo = new Image();
                logo.src = '/imgs/logo_text_dark.png';
                await logo.decode();
            });
            const canvas = page.locator('#paper canvas.maplibregl-canvas');
            await expect.poll(async () => (await preview(canvas)).color).toEqual(raster);
            await use(canvas);
        } finally {
            const deleted = await page.request.delete(`/api/v1/trail/${id}`);
            expect.soft(deleted.ok(), `Delete trail ${id}: ${await deleted.text()}`).toBeTruthy();
        }
    },
});

test.use({
    locale: 'en-US', viewport: { width: 1600, height: 1300 }, deviceScaleFactor: 1,
    launchOptions: { args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'] },
});
test.setTimeout(60_000);

async function expectPdf(page: Page, path: string, mapWidthMm: number, pixels: number, profilePpi: number) {
    const [download] = await Promise.all([page.waitForEvent('download'), printButton(page).click()]);
    await download.saveAs(path);
    const pdf = await readFile(path, 'latin1');
    expect(pdf.startsWith('%PDF-')).toBe(true);
    // jsPDF emits the map as the first image object (/I0); read its pixel
    // width and its placement width in points from the actual download.
    const image = pdf.match(/\/Subtype \/Image\s+\/Width (\d+)/);
    const placement = pdf.match(/\n([\d.]+) 0 0 [\d.]+ [\d.]+ [-\d.]+ cm\n\/I0 Do\n/);
    expect(image, 'Downloaded PDF is missing the embedded map image width').not.toBeNull();
    expect(placement, 'Downloaded PDF is missing the placement for the map image (/I0)').not.toBeNull();
    expect(Number(image![1]), 'PDF map pixel width at the expected resolution').toBe(pixels);
    const points = Number(placement![1]);
    expect(points * 25.4 / 72).toBeCloseTo(mapWidthMm, 4);

    // Check the profile's actual native dimensions against the fitted PDF box,
    // including when the effective map PPI falls below the selected target.
    const profilePlacement = pdf.match(/^([\d.]+) 0 0 ([\d.]+) [-\d.]+ [-\d.]+ cm\n\/I2 Do$/m);
    expect(profilePlacement, 'Downloaded PDF is missing the elevation profile placement').not.toBeNull();
    const profileId = pdf.match(/^\/I2 (\d+ 0) R$/m)?.[1];
    const profile = pdf.match(new RegExp(`^${profileId} obj\\n<<\\n/Type /XObject\\n/Subtype /Image\\n/Width (\\d+)\\n/Height (\\d+)$`, 'm'));
    expect(profile, 'Downloaded PDF is missing the native elevation profile dimensions').not.toBeNull();
    for (const axis of [1, 2]) {
        const minimum = Math.ceil(Number(profilePlacement![axis]) * profilePpi / 72);
        const size = Number(profile![axis]);
        expect(size).toBeGreaterThanOrEqual(minimum);
        expect(size).toBeLessThanOrEqual(minimum + 2); // One scalar DPR rounds both axes.
    }
    await expect(printButton(page)).toHaveAttribute('aria-busy', 'false');
    await expect(page.getByText(/last export:/i)).toHaveCount(0);
}

function previewWidthMm(canvas: Locator, paperWidthMm: number) {
    return canvas.evaluate((el, width) =>
        el.getBoundingClientRect().width / el.closest('#paper')!.getBoundingClientRect().width * width,
    paperWidthMm);
}

function paintedGrid(canvas: Locator, tileRed: number) {
    return canvas.evaluate((el: HTMLCanvasElement, red) => {
        const { width, height } = el;
        const probe = document.createElement('canvas');
        probe.width = width;
        probe.height = height;
        const ctx = probe.getContext('2d')!;
        ctx.drawImage(el, 0, 0);
        const { data } = ctx.getImageData(0, 0, width, height);
        // The solid tile is overwhelmingly the main color; counting pixels
        // avoids sampling a spot that happens to be crossed by a grid line.
        let tilePixels = 0;
        for (let i = 0; i < data.length; i += 4) {
            if (data[i] === red && data[i + 3] === 255) tilePixels++;
        }
        const shaded = (x: number, y: number) => {
            const delta = red - data[4 * (y * width + x)];
            return delta >= 4 && delta < 48; // Translucent grid, not the dark blue route.
        };
        const parallels: number[] = [];
        const meridians: number[] = [];
        // Look for long straight spans away from edge labels and the route.
        for (let y = Math.floor(height * 0.2); y < height * 0.8; y++) {
            let hits = 0;
            for (let x = Math.floor(width * 0.12); x < width * 0.38; x += 2) if (shaded(x, y)) hits++;
            if (hits > width * 0.1) parallels.push(y);
        }
        for (let x = Math.floor(width * 0.2); x < width * 0.8; x++) {
            let hits = 0;
            for (let y = Math.floor(height * 0.24); y < height * 0.76; y += 2) if (shaded(x, y)) hits++;
            if (hits > height * 0.2) meridians.push(x);
        }
        return {
            tilePainted: tilePixels > width * height / 2,
            hasGrid: parallels.length > 0 && meridians.length > 0,
            parallels,
            meridians,
        };
    }, tileRed);
}

test('paints the enabled grid after base style loads without moving the map', async ({ page, printCanvas }, info) => {
    const origin = new URL(page.url()).origin;
    await page.route('https://basemaps.cartocdn.com/gl/positron-gl-style/style.json', route => route.fulfill({ json: {
        version: 8,
        glyphs: `${origin}/print-fixture/glyphs/{fontstack}/{range}.pbf`,
        sources: { replacement: { type: 'raster', tiles: [`${origin}/print-fixture/replacement/{z}/{x}/{y}.png`], tileSize: 256 } },
        layers: [{ id: 'replacement', type: 'raster', source: 'replacement', paint: { 'raster-fade-duration': 0 } }],
    } }));
    // A different solid tile proves we are sampling the new style, not the previous frame.
    await page.route('**/print-fixture/replacement/**', route => route.fulfill({
        body: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGN4++oSAAVxAqrnSyTcAAAAAElFTkSuQmCC', 'base64'),
        contentType: 'image/png',
    }));
    const grid = page.getByLabel('Grid', { exact: true });
    await expect(grid).toHaveValue('degree');
    await expect.poll(() => paintedGrid(printCanvas, raster[0])).toMatchObject({ tilePainted: true, hasGrid: true });
    const startup = await paintedGrid(printCanvas, raster[0]);

    await page.getByRole('button', { name: 'toggle style switcher' }).click();
    await page.getByRole('radio', { name: 'Carto Light', exact: true }).check();
    await page.getByRole('button', { name: 'close style switcher' }).click();
    await expect.poll(() => paintedGrid(printCanvas, 237)).toEqual(startup);

    const widthMm = await previewWidthMm(printCanvas, 210);
    await expectPdf(page, info.outputPath('after-style-change.pdf'), widthMm, Math.round(widthMm * 300 / 25.4), 300);
    await grid.selectOption('off');
    await expect.poll(() => paintedGrid(printCanvas, 237)).toEqual({
        tilePainted: true, hasGrid: false, parallels: [], meridians: [],
    });
});

test('uses the selected print resolution for the map and profile in portrait and landscape PDFs', async ({ page, printCanvas }, info) => {
    const resolution = page.getByLabel('Print resolution');
    await expect(resolution).toHaveValue('print-quality');
    for (const [orientation, paperWidthMm] of [
        ['portrait', 210], ['landscape', 297],
    ] as const) {
        await page.getByLabel('Orientation').selectOption(orientation);
        for (const [preset, ppi] of [['print-quality', 300], ['compact', 150]] as const) {
            await resolution.selectOption(preset);
            const widthMm = await previewWidthMm(printCanvas, paperWidthMm);
            const pixels = Math.round(widthMm * ppi / 25.4);
            await expectPdf(page, info.outputPath(`${orientation}-${preset}.pdf`), widthMm, pixels, ppi);
            const { width, height, cssSize } = await preview(printCanvas);
            expect([width, height]).toEqual(cssSize);
        }
    }
});

test('downloads the preview on WebGL loss, then restores it and exports at full width', async ({ page, printCanvas }, info) => {
    await page.getByLabel('Grid').selectOption('off');
    const before = await preview(printCanvas);
    const widthMm = await previewWidthMm(printCanvas, 210);
    const pixels = Math.round(widthMm * 300 / 25.4);
    expect([before.width, before.height]).toEqual(before.cssSize);
    await printCanvas.evaluate((canvas: HTMLCanvasElement) => {
        const extension = canvas.getContext('webgl2')!.getExtension('WEBGL_lose_context');
        if (!extension) throw new Error('WEBGL_lose_context is unavailable');
        const previewWidth = canvas.width;
        canvas.addEventListener('webglcontextlost', () => setTimeout(() => extension.restoreContext(), 0), { once: true });
        canvas.addEventListener('webglcontextrestored', () => {
            canvas.dataset.printContextRestored = 'true';
        }, { once: true });
        const observer = new MutationObserver(() => {
            if (canvas.width <= previewWidth) return;
            observer.disconnect();
            canvas.dataset.printLossWidth = String(canvas.width);
            extension.loseContext();
        });
        observer.observe(canvas, { attributes: true, attributeFilter: ['width'] });
    });

    await expectPdf(page, info.outputPath('preview-fallback.pdf'), widthMm, before.width, 300);
    await expect(printCanvas).toHaveAttribute('data-print-loss-width', String(pixels));
    await expect(printCanvas).toHaveAttribute('data-print-context-restored', 'true');
    await expect.poll(() => preview(printCanvas)).toEqual(before);

    await expectPdf(page, info.outputPath('after-restoration.pdf'), widthMm, pixels, 300);
    await expect.poll(() => preview(printCanvas)).toEqual(before);
});
