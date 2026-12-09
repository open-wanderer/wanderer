import { expect, test, type Page } from '@playwright/test';
import { svelte, vitePreprocess } from '@sveltejs/vite-plugin-svelte';
import tailwindcss from '@tailwindcss/vite';
import { readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { build } from 'vite';

const root = fileURLToPath(new URL('../../../', import.meta.url));
const origin = 'https://print-elevation.test';
// Around 375 m between points; the 130 m steps reach the steepest gradient bin.
const track = [140, 160, 180, 310, 440, 570, 700, 700, 620, 575, 505, 435]
    .map((elevation, i) => `<trkpt lat="${47 + i / 500}" lon="${8 + i / 250}"><ele>${elevation}</ele></trkpt>`)
    .join('');
const trail = {
    id: 'trail0000000001', name: 'Fixture trail', location: 'Fixture valley',
    lat: 47, lon: 8, distance: 4200, duration: 3600, elevation_gain: 560, elevation_loss: 265,
    expand: { gpx_data: `<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>${track}</trkseg></trk></gpx>` },
};
// Long footer text and wide stats exercise the proportional PDF profile fit.
const fittedTrail = {
    ...trail,
    distance: 150200, duration: 360000, elevation_gain: 10500, elevation_loss: 11400,
    location: 'Fixture mountains / North ridge / Lower valley / West foothills / Southern plateau / High basin / Eastern spur / Upper pass',
};

// Mount the actual print page and map independently of SvelteKit's data loading.
// The chart, theme store, map engine and PDF export are not stubbed.
async function buildFixture() {
    const result = await build({
        root, configFile: false, logLevel: 'error',
        resolve: { alias: { '#lib': root + 'src/lib' } },
        plugins: [svelte({ configFile: false, preprocess: vitePreprocess() }), tailwindcss(), {
            name: 'print-elevation-fixture', enforce: 'pre',
            resolveId(id) {
                if (id === root + 'src/lib/stores/trail_store.ts') return '\0fixture:trail';
                if (id.startsWith('fixture:') || id === '$app/state' || id === '$app/env') return `\0${id}`;
            },
            load(id) {
                if (id === '\0$app/state') return `
                    const url = new URL(location.href);
                    export const page = { url, data: { settings: { unit: url.searchParams.get("unit") ?? "metric" } } };
                `;
                if (id === '\0$app/env') return 'export const browser = true;';
                if (id === '\0fixture:trail') return `
                    import { writable } from 'svelte/store';
                    export const trail = writable(location.search === '?fit-profile'
                        ? ${JSON.stringify(fittedTrail)} : ${JSON.stringify(trail)});
                `;
                if (id === '\0fixture:entry') return `
                    import { mount, tick } from 'svelte';
                    import { addMessages, init } from 'svelte-i18n';
                    import { Chart } from 'chart.js';
                    import { trail } from 'fixture:trail';
                    import { get } from 'svelte/store';
                    import { toggleTheme } from '#lib/stores/theme_store.ts';
                    import Map from '#lib/components/trail/map_with_elevation_maplibre.svelte';
                    import Print from '${root}src/routes/map/trail/[handle]/[id]/print/+page.svelte';
                    import '${root}src/css/app.css';
                    import '${root}src/css/theme.css';
                    addMessages('en', { print: 'Print' });
                    init({ initialLocale: 'en', fallbackLocale: 'en' });

                    // CanvasGradient does not expose its stops. Record them without replacing the renderer.
                    const gradients = new WeakMap();
                    let gradientId = 0;
                    const createLinearGradient = CanvasRenderingContext2D.prototype.createLinearGradient;
                    CanvasRenderingContext2D.prototype.createLinearGradient = function (...axis) {
                        const gradient = createLinearGradient.apply(this, axis);
                        gradients.set(gradient, { id: ++gradientId, axis, stops: [] });
                        return gradient;
                    };
                    const addColorStop = CanvasGradient.prototype.addColorStop;
                    CanvasGradient.prototype.addColorStop = function (offset, color) {
                        addColorStop.call(this, offset, color);
                        gradients.get(this)?.stops.push({ offset, color });
                    };

                    const chartId = 'elevation-profile-chart';
                    const toDataURL = HTMLCanvasElement.prototype.toDataURL;
                    const capture = { attempts: [], failNext: false };
                    let drawn;
                    let exportDraws = 0;
                    function raster() {
                        const chart = Chart.getChart(chartId);
                        const { canvas, currentDevicePixelRatio, config } = chart;
                        const { width, height } = canvas.getBoundingClientRect();
                        return {
                            css: [width, height],
                            logical: [chart.width, chart.height],
                            pixels: [canvas.width, canvas.height],
                            style: canvas.style.cssText,
                            dpr: currentDevicePixelRatio,
                            configuredDpr: config.options.devicePixelRatio ?? null,
                        };
                    }
                    Chart.register({
                        id: 'observeProfileRaster',
                        afterDraw({canvas, ctx, config}) {
                            if (canvas.id !== chartId) return;
                            drawn = [canvas.width, canvas.height, ctx.getTransform().a];
                            if (config.options.devicePixelRatio !== undefined) exportDraws++;
                        },
                    });
                    HTMLCanvasElement.prototype.toDataURL = function (...args) {
                        if (this.id === chartId) {
                            capture.attempts.push({ frame: raster(), drawn, exportDraws });
                            exportDraws = 0;
                            if (capture.failNext) {
                                capture.failNext = false;
                                throw new Error('Injected profile encoding failure');
                            }
                        }
                        return toDataURL.apply(this, args);
                    };

                    const target = document.getElementById('fixture');
                    if (location.pathname.endsWith('/print')) mount(Print, { target });
                    else mount(Map, { target, props: { trails: [get(trail)] } });
                    window.elevationFixture = {
                        capture,
                        raster,
                        previewPng: () => toDataURL.call(Chart.getChart(chartId).canvas),
                        async toggleTheme() { toggleTheme(); await tick(); },
                        setTrack(gpx_data) {
                            trail.update(data => ({ ...data, expand: { ...data.expand, gpx_data } }));
                        },
                        profile() {
                            const chart = Chart.getChart('elevation-profile-chart');
                            const options = chart?.getDatasetMeta(0).dataset?.options;
                            const stroke = gradients.get(options?.borderColor);
                            if (!stroke || chart.data.labels.length < 5) return;
                            const { x, y } = chart.options.scales;
                            const { labels, datasets: [{ data }] } = chart.data;
                            return {
                                stroke,
                                // Chart.js Filler reads the resolved line options, not the raw dataset.
                                fill: gradients.get(options.backgroundColor) ?? options.backgroundColor,
                                fillEnabled: options.fill,
                                axisColors: [x.ticks.color, y.ticks.color, y.grid.color],
                                gridVisible: y.grid.display,
                                grade: 100 * (data[4] - data[3]) / (1000 * (labels[4] - labels[3])),
                                plotWidth: chart.chartArea.width,
                                borderWidth: options.borderWidth,
                            };
                        },
                        fillPixels() {
                            const chart = Chart.getChart('elevation-profile-chart');
                            const { ctx, currentDevicePixelRatio: dpr } = chart;
                            const points = chart.getDatasetMeta(0).data;
                            const base = chart.scales.y.getBasePixel();
                            return [2, 6].map(index => {
                                const { x, y } = points[index];
                                const pixel = (depth) => Array.from(ctx.getImageData(
                                    Math.floor(x * dpr), Math.floor((y + (base - y) * depth) * dpr), 1, 1,
                                ).data);
                                return { stroke: pixel(0), interior: [pixel(0.25), pixel(0.65)] };
                            });
                        },
                    };
                `;
            },
        }],
        build: { write: false, cssCodeSplit: false, rolldownOptions: { input: 'fixture:entry', output: { entryFileNames: 'fixture.js' } } },
    });
    if (Array.isArray(result) || !('output' in result)) throw new Error('Expected a single fixture build');
    return new Map(result.output.map(file => ['/' + file.fileName, file.type === 'chunk' ? file.code : file.source]));
}

type Theme = 'light' | 'dark';
const axisColors = {
    paper: ['#000c', '#000c', '#0002'],
    light: ['#0009', '#0009', '#0002'],
    dark: ['#ddd8', '#ddd8', '#ddd2'],
};
const screenFill = { light: '#242734', dark: '#191b24' };
// Resolved stroke stops for this GPX in the published draft, including the repeated zero offset.
const draftOffsets = [0, 0, 0.2727538386138393, 0.6363946307015648, 0.8182017433715378, 1];
const draftColors = {
    paper: ['#0d0887', '#6300a7', '#838812', '#b36732', '#bc5b49', '#0d0887'],
    screen: ['#0d0887', '#6300a7', '#f0f921', '#f68d45', '#e76f5a', '#0d0887'],
};
type Gradient = {
    id: number;
    axis: [number, number, number, number];
    stops: { offset: number; color: string }[];
};
type RenderedProfile = {
    stroke: Gradient;
    fill: Gradient | string;
    fillEnabled: boolean;
    axisColors: string[];
    gridVisible: boolean;
    grade: number;
    plotWidth: number;
    borderWidth: number;
};
type RasterFrame = {
    css: number[];
    logical: number[];
    pixels: number[];
    style: string;
    dpr: number;
    configuredDpr: number | null;
};
type FixtureWindow = Window & {
    elevationFixture?: {
        capture: { attempts: { frame: RasterFrame; drawn: number[]; exportDraws: number }[]; failNext: boolean };
        raster: () => RasterFrame;
        previewPng: () => string;
        toggleTheme: () => Promise<void>;
        setTrack: (gpx: string) => void;
        profile: () => RenderedProfile | undefined;
        fillPixels: () => { stroke: number[]; interior: number[][] }[];
    };
};

let assets: Awaited<ReturnType<typeof buildFixture>>;
test.beforeAll(async () => { assets = await buildFixture(); });

async function openFixture(page: Page, theme: Theme, print: boolean, query = '') {
    page.on('pageerror', error => { throw error; });
    await page.route('**/*', async route => {
        const url = new URL(route.request().url());
        if (url.origin !== origin) return route.abort();
        const path = url.pathname;
        const asset = assets.get(path);
        if (asset) return route.fulfill({
            contentType: path.endsWith('.css') ? 'text/css' : /\.m?js$/.test(path) ? 'text/javascript' : 'application/octet-stream',
            body: typeof asset === 'string' ? asset : Buffer.from(asset),
        });
        if (path === '/styles/ofm.json') return route.fulfill({ json: {
            version: 8, sources: {}, glyphs: origin + '/glyphs/{fontstack}/{range}.pbf',
            layers: [{ id: 'background', type: 'background', paint: { 'background-color': '#dae5df' } }],
        } });
        if (path.startsWith('/glyphs/')) return route.fulfill({ body: '' });
        if (path === '/favicon.png' || path === '/imgs/logo_text_dark.png' || path.startsWith('/fonts/')) {
            return route.fulfill({ path: root + 'static' + path });
        }
        if (path.startsWith('/map/trail/')) {
            const styles = [...assets.keys()].filter(file => file.endsWith('.css'))
                .map(file => `<link rel="stylesheet" href="${file}">`).join('');
            return route.fulfill({ contentType: 'text/html', body: `<!doctype html><html class="${theme}"><head>${styles}</head>
                <body class="bg-background text-content"><div id="fixture" style="height: 440px"></div>
                <script type="module" src="/fixture.js"></script></body></html>` });
        }
        return route.fulfill({ status: 404 });
    });
    await page.goto(`${origin}/map/trail/fixture/${trail.id}${print ? '/print' : ''}${query}`);
}

function expectGradientFill({ fill, stroke, plotWidth }: RenderedProfile) {
    if (typeof fill === 'string') throw new Error(`Expected a print fill gradient, got ${fill}`);
    expect(fill.axis).toEqual(stroke.axis);
    expect(fill.axis[1]).toBe(fill.axis[3]); // Horizontal only.
    expect(fill.axis[2] - fill.axis[0]).toBe(plotWidth);
    expect(fill.stops).toEqual(stroke.stops.map(({ offset, color }) => ({ offset, color: `${color}22` })));
    return fill;
}

async function expectFillPixels(page: Page) {
    const samples = await page.evaluate(() => (window as FixtureWindow).elevationFixture!.fillPixels());
    expect(samples[0].interior[0]).not.toEqual(samples[1].interior[0]);
    for (const { stroke, interior } of samples) {
        expect(stroke[3]).toBe(255);
        for (const pixel of interior) {
            expect(pixel[3]).toBe(0x22);
            // Allow one quantization step in the premultiplied canvas channels.
            for (let channel = 0; channel < 3; channel++) {
                expect(Math.abs(pixel[channel] - stroke[channel]) * pixel[3] / 255).toBeLessThanOrEqual(1);
            }
        }
    }
}

async function expectChartInteraction(page: Page) {
    const chart = page.locator('#elevation-profile-chart');
    const marker = page.locator('#elevation-marker');
    await chart.hover({ position: { x: 40, y: 50 } });
    await expect(marker).toHaveCSS('opacity', '1');
    const position = await marker.evaluate(el => getComputedStyle(el).transform);
    await chart.hover({ position: { x: 150, y: 50 } });
    await expect(marker).not.toHaveCSS('transform', position);
    await page.getByRole('button', { name: 'Print!', exact: true }).hover();
    await expect(marker).toHaveCSS('opacity', '0');
}

function pdfImagePlacement(pdf: string, image: string) {
    const placements = [...pdf.matchAll(new RegExp(`^([\\d.]+) 0 0 ([\\d.]+) ([-\\d.]+) ([-\\d.]+) cm\\n/${image} Do$`, 'gm'))];
    expect(placements, `Expected one jsPDF placement for ${image}`).toHaveLength(1);
    const [width, height, left, bottom] = placements[0].slice(1).map(pt => Number(pt) * 25.4 / 72);
    return { width, height, left, bottom };
}

function pdfRulerText(pdf: string) {
    // Decode the embedded font's glyphs from jsPDF's uncompressed page stream.
    const [, fontId, cmapId] = pdf.match(
        /^(\d+) 0 obj\n<<\n\/Type \/Font\n\/Subtype \/Type0\n\/ToUnicode (\d+) 0 R\n\/BaseFont \/IBMPlexSans-Regular$/m,
    ) ?? [];
    const font = pdf.match(new RegExp(`^/(F\\d+) ${fontId} 0 R$`, 'm'))?.[1];
    const cmap = pdf.match(new RegExp(`^${cmapId} 0 obj\\n[\\s\\S]*?\\nstream\\n([\\s\\S]*?)\\nendstream$`, 'm'))?.[1];
    if (!font || !cmap) throw new Error('Missing PDF ruler font or Unicode mapping');
    const unicode = new Map([...cmap.matchAll(/^<([\da-f]{4})><([\da-f]{4})>$/gm)]
        .map(([, glyph, code]) => [glyph, String.fromCharCode(parseInt(code, 16))]));
    const [content] = pdf.split('\nendstream\n', 1);
    return [...content.matchAll(/^BT\n([\s\S]*?)\nET$/gm)]
        .filter(([, block]) => block.startsWith(`/${font} `))
        .map(([, block]) => {
            const glyphs = block.match(/^<([\da-f]+)> Tj$/m)?.[1].match(/.{4}/g) ?? [];
            return glyphs.map(glyph => unicode.get(glyph) ?? '\uFFFD').join('').replace(/\s+/g, ' ');
        })
        .filter(text => /^(?:\d+(?:\.\d+)?|MI|KM)$|^Scale:/.test(text));
}

for (const [unit, label] of [['imperial', 'MI'], ['metric', 'KM']] as const) {
    test(`exports the ${unit} ruler unit, ticks and scale from the preview`, async ({ page }, testInfo) => {
        await openFixture(page, 'light', true, `?unit=${unit}`);
        await expect(page.locator('#paper #elevation-profile-chart')).toBeVisible();
        await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.naturalWidth)).toBeGreaterThan(0);
        await page.evaluate(async () => {
            const logo = new Image();
            logo.src = '/imgs/logo_text_dark.png';
            await logo.decode();
        });

        const [download] = await Promise.all([
            page.waitForEvent('download'),
            page.getByRole('button', { name: 'Print!', exact: true }).click(),
        ]);
        const path = testInfo.outputPath(`ruler-${unit}.pdf`);
        await download.saveAs(path);

        // Compare against the settled preview; the map may still be fitting at first render.
        const ruler = page.locator('#ruler text');
        await expect(ruler.last()).toHaveText(label);
        const ticksAndUnit = await ruler.allTextContents();
        expect(ticksAndUnit.length).toBeGreaterThanOrEqual(3);
        const scale = (await page.locator('#ruler + span').innerText()).replace(/\s+/g, ' ').trim();
        expect(scale).toMatch(/^Scale: 1 : \d+$/);
        expect(pdfRulerText(await readFile(path, 'latin1'))).toEqual([...ticksAndUnit, scale]);
    });
}

test('exports the full preview profile box when there is room in landscape', async ({ page }, testInfo) => {
    await openFixture(page, 'light', true);
    const chart = page.locator('#paper #elevation-profile-chart');
    await expect(chart).toBeVisible();
    const preview = () => chart.evaluate(el => {
        const paper = el.closest('#paper')!;
        const chart = el.getBoundingClientRect();
        const map = paper.querySelector('canvas.maplibregl-canvas')!.getBoundingClientRect();
        return {
            pageWidth: paper.getBoundingClientRect().width,
            width: chart.width,
            height: chart.height,
            gap: Math.max(0, chart.top - map.bottom),
        };
    });
    const portrait = await preview();
    await page.locator('#print-orientation').selectOption('landscape');
    await expect.poll(async () => (await preview()).width).toBeGreaterThan(portrait.width);
    await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.naturalWidth)).toBeGreaterThan(0);
    await page.evaluate(async () => {
        const logo = new Image();
        logo.src = '/imgs/logo_text_dark.png';
        await logo.decode();
    });

    const layout = await preview();
    expect(layout.width / layout.pageWidth).toBeGreaterThan(0.5);
    const [download] = await Promise.all([
        page.waitForEvent('download'),
        page.getByRole('button', { name: 'Print!', exact: true }).click(),
    ]);
    const path = testInfo.outputPath('landscape.pdf');
    await download.saveAs(path);
    const pdf = await readFile(path, 'latin1');
    // jsPDF paints the map first and the profile after the QR code.
    const map = pdfImagePlacement(pdf, 'I0');
    const profile = pdfImagePlacement(pdf, 'I2');
    const mmPerCssPixel = 297 / layout.pageWidth;
    expect(profile.width).toBeCloseTo(layout.width * mmPerCssPixel, 5);
    expect(profile.height).toBeCloseTo(layout.height * mmPerCssPixel, 5);
    expect(profile.left + profile.width).toBeCloseTo(297 - 8, 5);
    expect(map.bottom - (profile.bottom + profile.height)).toBeCloseTo(layout.gap * mmPerCssPixel, 5);
    expect(await preview()).toEqual(layout);
});

for (const { dpr, paper, mm, targetPpi } of [
    { dpr: 1, paper: 'a4', mm: [210, 297], targetPpi: 300 },
    { dpr: 2, paper: 'letter', mm: [215.9, 279.4], targetPpi: 300 },
    { dpr: 2, paper: 'letter', mm: [215.9, 279.4], targetPpi: 150 },
]) {
    test.describe(`browser DPR ${dpr}`, () => {
        test.use({ deviceScaleFactor: dpr });
        test(`downloads a native ${targetPpi} ppi profile after an immediate change to ${paper}`, async ({ page }, testInfo) => {
            await openFixture(page, 'light', true, '?fit-profile');
            await expect.poll(() => page.evaluate(() => (window as FixtureWindow).elevationFixture?.profile())).toBeDefined();
            await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.naturalWidth)).toBeGreaterThan(0);
            await page.evaluate(async () => {
                const logo = new Image();
                logo.src = '/imgs/logo_text_dark.png';
                await logo.decode();
            });
            const button = page.getByRole('button', { name: 'Print!', exact: true });
            const size = page.locator('#print-paper-size');
            if (targetPpi === 150) await page.locator('#print-map-resolution').selectOption('compact');
            const raster = () => page.evaluate(() => (window as FixtureWindow).elevationFixture!.raster());
            const previewPng = () => page.evaluate(() => (window as FixtureWindow).elevationFixture!.previewPng());
            const previewA4 = await raster();
            if (paper === 'letter') {
                await size.selectOption('letter');
                await expect.poll(async () => (await raster()).css[0]).toBeGreaterThan(previewA4.css[0]);
            }
            const preview = await raster();
            const png = await previewPng();
            expect(preview).toMatchObject({ dpr, configuredDpr: null });
            const downloads: string[] = [];
            page.on('download', file => downloads.push(file.suggestedFilename()));

            if (dpr === 1) {
                await page.evaluate(() => { (window as FixtureWindow).elevationFixture!.capture.failNext = true; });
                const failure = page.waitForEvent('console', message =>
                    message.type() === 'error' && message.text().includes('Injected profile encoding failure'));
                await button.click();
                await failure;
                await expect(button).toHaveAttribute('aria-busy', 'false');
                expect(downloads).toHaveLength(0);
                expect(await raster()).toEqual(preview);
                expect(await previewPng()).toBe(png);
                await expectChartInteraction(page);
            }

            await size.selectOption(paper === 'a4' ? 'letter' : 'a4');
            await expect.poll(async () => (await raster()).css[0]).not.toBe(preview.css[0]);
            const [download] = await Promise.all([
                page.waitForEvent('download'),
                size.evaluate((select: HTMLSelectElement, paper) => {
                    select.value = paper;
                    select.dispatchEvent(new Event('change', { bubbles: true }));
                    document.querySelector<HTMLButtonElement>('.print-details button')!.click();
                }, paper),
            ]);
            const path = testInfo.outputPath('profile.pdf');
            await download.saveAs(path);
            await expect(button).toHaveAttribute('aria-busy', 'false');
            expect(await raster()).toEqual(preview);
            expect(await previewPng()).toBe(png);
            await expectChartInteraction(page);
            expect(downloads).toEqual(['Fixture trail.pdf']);

            // jsPDF paints the profile after the map and QR code. Read its
            // placement in points and the native pixel size of that XObject.
            const pdf = await readFile(path, 'latin1');
            const mediaBox = pdf.match(/^\/MediaBox \[0 0 ([\d.]+) ([\d.]+)\]$/m);
            expect(mediaBox!.slice(1).map(pt => Number(pt) * 25.4 / 72)).toEqual(mm.map(n => expect.closeTo(n, 6)));
            const profileBox = pdfImagePlacement(pdf, 'I2');
            const paperWidth = await page.locator('#paper').evaluate(el => el.getBoundingClientRect().width);
            expect(profileBox.width).toBeLessThan(preview.css[0] * mm[0] / paperWidth);
            expect(profileBox.width / profileBox.height).toBeCloseTo(preview.css[0] / preview.css[1], 6);
            // The location reaches the logo's column in these fixtures. The
            // fitted chart ends 5 mm before the latest safe separator.
            const logo = pdfImagePlacement(pdf, 'I3');
            expect(profileBox.bottom - (logo.bottom + logo.height)).toBeCloseTo(5 + 11 + 2, 6);
            const imageDictionary = (id: string) =>
                pdf.match(new RegExp(`^${id} obj\\n<<\\n([\\s\\S]+?)\\n>>\\nstream\\n`, 'm'))![1];
            const profileImage = imageDictionary(pdf.match(/^\/I2 (\d+ 0) R$/m)![1]);
            const mask = imageDictionary(profileImage.match(/^\/SMask (\d+ 0) R$/m)![1]);
            for (const image of [profileImage, mask]) {
                expect(image).toContain('/Filter /FlateDecode');
            }
            const pixels = profileImage.match(/^\/Width (\d+)\n\/Height (\d+)$/m)!.slice(1).map(Number);
            for (const [axis, sizeMm] of [profileBox.width, profileBox.height].entries()) {
                const minimum = Math.ceil(sizeMm / 25.4 * targetPpi);
                expect(pixels[axis]).toBeGreaterThanOrEqual(minimum);
                expect(pixels[axis]).toBeLessThanOrEqual(minimum + 2);
            }

            const attempts = await page.evaluate(() => (window as FixtureWindow).elevationFixture!.capture.attempts);
            expect(attempts).toHaveLength(dpr === 1 ? 2 : 1);
            for (const { frame, drawn, exportDraws } of attempts) {
                expect(frame).toMatchObject({ logical: preview.logical, pixels });
                // Chart.js may round the transient CSS box; the restored preview above must match exactly.
                frame.css.forEach((css, axis) => expect(Math.abs(css - preview.css[axis])).toBeLessThan(0.1));
                if (targetPpi === 150) expect(frame.dpr).toBeLessThan(dpr);
                else expect(frame.dpr).toBeGreaterThan(dpr);
                expect(exportDraws).toBe(1);
                expect(drawn.slice(0, 2)).toEqual(pixels);
                expect(drawn[2]).toBeCloseTo(frame.dpr, 6);
            }
        });
    });
}

for (const initialTheme of ['light', 'dark'] as const) {
    const newTheme = initialTheme === 'light' ? 'dark' : 'light';
    for (const print of [true, false]) {
        test(`${print ? 'print' : 'screen'} elevation fill and draft stroke from ${initialTheme} to ${newTheme}`, async ({ page }, testInfo) => {
            await openFixture(page, initialTheme, print);
            const chart = page.locator(print ? '#paper #elevation-profile-chart' : '#map #elevation-profile-chart');
            const profile = () => page.evaluate(() => (window as FixtureWindow).elevationFixture?.profile());
            const expectProfile = async (theme: Theme) => {
                await expect.poll(profile).toMatchObject({
                    axisColors: axisColors[print ? 'paper' : theme],
                    gridVisible: true,
                    fillEnabled: true,
                    ...(print ? {} : { fill: screenFill[theme] }),
                });
                const rendered = (await profile())!;
                expect(rendered.grade).toBeGreaterThanOrEqual(25);
                expect(rendered.borderWidth).toBe(3);
                expect(rendered.stroke.stops.map(stop => stop.color)).toEqual(draftColors[print ? 'paper' : 'screen']);
                draftOffsets.forEach((offset, i) => expect(rendered.stroke.stops[i].offset).toBeCloseTo(offset, 10));
                if (print) await expectFillPixels(page);
                return rendered;
            };
            await expect(chart).toBeVisible();
            const initial = await expectProfile(initialTheme);

            if (print) {
                expectGradientFill(initial);
                await expect(page.locator('#paper')).toHaveCSS('background-color', 'rgb(255, 255, 255)');
                await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.complete && image.naturalWidth > 0)).toBe(true);
                const png = await chart.evaluate((canvas: HTMLCanvasElement) => canvas.toDataURL());
                await writeFile(testInfo.outputPath('preview-chart.png'), Buffer.from(png.split(',')[1], 'base64'));
                const download = page.waitForEvent('download');
                await page.getByRole('button', { name: 'Print!', exact: true }).click();
                await (await download).saveAs(testInfo.outputPath('trail.pdf'));
            }

            await page.evaluate(() => (window as FixtureWindow).elevationFixture!.toggleTheme());
            await expect(page.locator('html')).toHaveClass(newTheme);
            const beforeResize = await expectProfile(newTheme);

            if (print) {
                await page.locator('#paper').evaluate(paper => { paper.style.width = '24cm'; });
            } else {
                await page.setViewportSize({ width: 1360, height: 720 });
            }
            await expect.poll(async () => (await profile())?.plotWidth).toBeGreaterThan(beforeResize.plotWidth);
            const resized = await expectProfile(newTheme);

            if (print) {
                expect(resized.stroke.id).not.toBe(beforeResize.stroke.id);
                expect(resized.stroke.axis).not.toEqual(beforeResize.stroke.axis);
                expect(resized.stroke.stops).toEqual(beforeResize.stroke.stops);
                expect(expectGradientFill(resized).id).not.toBe(expectGradientFill(beforeResize).id);

                // The distances and elevation range are unchanged, but the slope stops must be rebuilt.
                const updatedTrack = trail.expand.gpx_data.replace('<ele>440</ele>', '<ele>350</ele>');
                await page.evaluate(gpx => (window as FixtureWindow).elevationFixture!.setTrack(gpx), updatedTrack);
                await expect.poll(async () => (await profile())?.stroke.stops[2]?.color).toBe('#a62098');
                const updated = (await profile())!;
                expect(updated.stroke.axis).toEqual(resized.stroke.axis);
                expect(expectGradientFill(updated).id).not.toBe(expectGradientFill(resized).id);
            }
        });
    }
}
