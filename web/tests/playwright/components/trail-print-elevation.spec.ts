import { expect, test, type Page } from '@playwright/test';
import { svelte, vitePreprocess } from '@sveltejs/vite-plugin-svelte';
import tailwindcss from '@tailwindcss/vite';
import { readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { decodePDFRawStream, PDFArray, PDFDocument, PDFRawStream } from 'pdf-lib';
import { build } from 'vite';
import type { PrintProfilePlacement } from '../../../src/lib/util/print-profile/print_profile_pdf';

const root = fileURLToPath(new URL('../../../', import.meta.url));
const origin = 'https://print-elevation.test';
const profileError = 'Cannot print this trail because its elevation profile could not be drawn.';
const mapError = 'Error printing map';
// Around 375 m between points; the 130 m steps reach the steepest gradient bin.
const track = [140, 160, 180, 310, 440, 570, 700, 700, 620, 575, 505, 435]
    .map((elevation, i) => `<trkpt lat="${47 + i / 500}" lon="${8 + i / 250}"><ele>${elevation}</ele></trkpt>`)
    .join('');
const gpxFor = (points: string) => `<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>${points}</trkseg></trk></gpx>`;
const trail = {
    id: 'trail0000000001', name: 'Fixture trail', location: 'Fixture valley',
    lat: 47, lon: 8, distance: 4200, duration: 3600, elevation_gain: 560, elevation_loss: 265,
    expand: { gpx_data: gpxFor(track) },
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
                if (id === '\0$app/state') return 'export const page = { url: new URL(location.href), data: window.fixtureNoSettings ? {} : { settings: { unit: window.fixtureUnit ?? "metric" } } };';
                if (id === '\0$app/env') return 'export const browser = true;';
                if (id === '\0fixture:trail') return `
                    import { writable } from 'svelte/store';
                    const initial = ${JSON.stringify(trail)};
                    if (window.fixtureGpx !== undefined) initial.expand.gpx_data = window.fixtureGpx;
                    if (window.fixtureLocation !== undefined) initial.location = window.fixtureLocation;
                    Object.assign(initial, window.fixtureStats);
                    export const trail = writable(initial);
                `;
                if (id === '\0fixture:entry') return `
                    import { mount, tick } from 'svelte';
                    import { addMessages, init } from 'svelte-i18n';
                    import { Chart } from 'chart.js';
                    import { area, curveMonotoneX, line } from 'd3-shape';
                    import { trail } from 'fixture:trail';
                    import { get } from 'svelte/store';
                    import messages from '#lib/i18n/locales/en.json';
                    import GPX from '#lib/models/gpx/gpx.ts';
                    import { toggleTheme } from '#lib/stores/theme_store.ts';
                    import { toastStore } from '#lib/stores/toast_store.svelte.ts';
                    import { createPrintProfileProjection, layoutPrintProfile, preparePrintProfile } from '#lib/util/print-profile/print_profile_layout.ts';
                    import { prepareProfileData } from '#lib/vendor/maplibre-elevation-profile/profile-data.ts';
                    import Map from '#lib/components/trail/map_with_elevation_maplibre.svelte';
                    import Print from '${root}src/routes/map/trail/[handle]/[id]/print/+page.svelte';
                    import '${root}src/css/app.css';
                    import '${root}src/css/theme.css';
                    addMessages('en', messages);
                    init({ initialLocale: 'en', fallbackLocale: 'en' });

                    // CanvasGradient does not expose its stops. Record them without replacing the renderer.
                    const gradients = new WeakMap();
                    let latestStroke;
                    const createLinearGradient = CanvasRenderingContext2D.prototype.createLinearGradient;
                    CanvasRenderingContext2D.prototype.createLinearGradient = function (...axis) {
                        const gradient = createLinearGradient.apply(this, axis);
                        if (this.canvas.id === 'elevation-profile-chart') {
                            latestStroke = { axis, stops: [] };
                            gradients.set(gradient, latestStroke);
                        }
                        return gradient;
                    };
                    const addColorStop = CanvasGradient.prototype.addColorStop;
                    CanvasGradient.prototype.addColorStop = function (offset, color) {
                        addColorStop.call(this, offset, color);
                        gradients.get(this)?.stops.push({ offset, color });
                    };
                    const postMessage = Worker.prototype.postMessage;
                    let sentProfile;
                    let profileDispatches = 0;
                    Worker.prototype.postMessage = function (message, ...args) {
                        if (message?.profile?.svg) {
                            sentProfile = message.profile;
                            profileDispatches++;
                        }
                        return postMessage.call(this, message, ...args);
                    };

                    const target = document.getElementById('fixture');
                    if (location.pathname.endsWith('/print')) mount(Print, { target });
                    else mount(Map, { target, props: { trails: [get(trail)] } });
                    window.elevationFixture = {
                        async toggleTheme() { toggleTheme(); await tick(); },
                        setTrack(gpx_data) {
                            trail.update(data => ({ ...data, expand: { ...data.expand, gpx_data } }));
                        },
                        sentProfile: () => sentProfile,
                        profileDispatches: () => profileDispatches,
                        latestToast: () => toastStore.toasts.at(-1),
                        projectedPaths(gpx, width) {
                            const data = GPX.parse(gpx).toGeoJSON();
                            const unit = window.fixtureUnit ?? 'metric';
                            const full = prepareProfileData(data, unit);
                            const finite = full.distances.flatMap((distance, i) => Number.isFinite(full.adjusted[i][2])
                                ? [{ distance, elevation: full.adjusted[i][2] }] : []);
                            const result = layoutPrintProfile(preparePrintProfile(data, unit), width);
                            if (result.kind !== 'ready') throw new Error(result.kind);
                            const { xDomain, yDomain, plotWidth, printPoints } = result.profile;
                            const { x, y } = createPrintProfileProjection(plotWidth, xDomain, yDomain);
                            const xAccessor = point => x(point.distance);
                            const yAccessor = point => y(point.elevation);
                            const expected = finite.length <= 16384 ? finite : printPoints;
                            return {
                                stroke: line().x(xAccessor).y(yAccessor).curve(curveMonotoneX)(expected),
                                fill: area().x(xAccessor).y0(y(Math.max(yDomain[0], Math.min(0, yDomain[1]))))
                                    .y1(yAccessor).curve(curveMonotoneX)(expected),
                                firstX: xAccessor(finite[0]), lastX: xAccessor(finite.at(-1)),
                                plotWidth, selected: printPoints.length, valid: finite.length,
                            };
                        },
                        profile() {
                            const chart = Chart.getChart('elevation-profile-chart');
                            if (!latestStroke || !chart || chart.data.labels.length < 5) return;
                            const { x, y } = chart.options.scales;
                            const [dataset] = chart.data.datasets;
                            return {
                                stroke: latestStroke,
                                fill: dataset.backgroundColor,
                                fillEnabled: dataset.fill,
                                axisColors: [x.ticks.color, y.ticks.color, y.grid.color],
                                gridVisible: y.grid.display,
                                plotWidth: chart.chartArea.width,
                                borderWidth: dataset.borderWidth,
                            };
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
    axis: [number, number, number, number];
    stops: { offset: number; color: string }[];
};
type RenderedProfile = {
    stroke: Gradient;
    fill: Gradient | string;
    fillEnabled: boolean;
    axisColors: string[];
    gridVisible: boolean;
    plotWidth: number;
    borderWidth: number;
};
type FixtureWindow = Window & {
    fixtureNoSettings?: boolean;
    fixtureUnit?: 'metric' | 'imperial';
    fixtureGpx?: string;
    fixtureLocation?: string;
    fixtureStats?: Pick<typeof trail, 'distance' | 'duration' | 'elevation_gain' | 'elevation_loss'>;
    elevationFixture?: {
        toggleTheme: () => Promise<void>;
        setTrack: (gpx: string) => void;
        profile: () => RenderedProfile | undefined;
        sentProfile: () => PrintProfilePlacement | undefined;
        profileDispatches: () => number;
        latestToast: () => { type: string; text: string } | undefined;
        projectedPaths: (gpx: string, width: number) => {
            stroke: string; fill: string; plotWidth: number;
            firstX: number; lastX: number; selected: number; valid: number;
        };
    };
};

async function expectPrintErrorToast(page: Page, text: string) {
    // The fixture mounts the print page without the global toast component.
    const published = await page.evaluate(() => (window as FixtureWindow).elevationFixture!.latestToast());
    expect(published).toMatchObject({ type: 'error', text });
}

let assets: Awaited<ReturnType<typeof buildFixture>>;
test.beforeAll(async () => { assets = await buildFixture(); });

async function warmPrintAssets(page: Page) {
    await page.evaluate(async () => {
        await document.fonts.ready;
        const logo = new Image();
        logo.src = '/imgs/logo_text_dark.png';
        await logo.decode();
    });
}

async function openFixture(page: Page, theme: Theme, print: boolean, regularFontGate?: Promise<void>) {
    page.on('pageerror', error => { throw error; });
    await page.route('**/*', async route => {
        const url = new URL(route.request().url());
        if (url.origin !== origin) return route.abort();
        const path = url.pathname;
        const asset = assets.get(path);
        if (asset) return route.fulfill({
            contentType: path.endsWith('.css') ? 'text/css' : /\.m?js$/.test(path) ? 'text/javascript'
                : path.endsWith('.wasm') ? 'application/wasm' : 'application/octet-stream',
            body: typeof asset === 'string' ? asset : Buffer.from(asset),
        });
        if (path === '/styles/ofm.json') return route.fulfill({ json: {
            version: 8, sources: {}, glyphs: origin + '/glyphs/{fontstack}/{range}.pbf',
            layers: [{ id: 'background', type: 'background', paint: { 'background-color': '#dae5df' } }],
        } });
        if (path.startsWith('/glyphs/')) return route.fulfill({ body: '' });
        if (path === '/favicon.png' || path === '/imgs/logo_text_dark.png' || path.startsWith('/fonts/')) {
            if (path === '/fonts/IBMPlexSans/IBMPlexSans-Regular.ttf') await regularFontGate;
            return route.fulfill({ path: root + 'static' + path });
        }
        if (path.startsWith('/map/trail/')) {
            const styles = [...assets.keys()].filter(file => file.endsWith('.css'))
                .map(file => `<link rel="stylesheet" href="${file}">`).join('');
            return route.fulfill({ contentType: 'text/html', body: `<!doctype html><html class="${theme}"><head>${styles}</head>
                <body class="bg-background text-content"><div id="fixture" style="height: 440px"></div>
                <link rel="preload" href="/imgs/logo_text_dark.png" as="image">
                <script type="module" src="/fixture.js"></script></body></html>` });
        }
        return route.fulfill({ status: 404 });
    });
    await page.goto(`${origin}/map/trail/fixture/${trail.id}${print ? '/print' : ''}`, {
        waitUntil: regularFontGate ? 'domcontentloaded' : 'load',
    });
    if (print && !regularFontGate) await warmPrintAssets(page);
}

for (const initialTheme of ['light', 'dark'] as const) {
    const newTheme = initialTheme === 'light' ? 'dark' : 'light';
    test(`screen keeps its Chart.js palette and fill from ${initialTheme} to ${newTheme}`, async ({ page }) => {
        await openFixture(page, initialTheme, false);
        const chart = page.locator('#map #elevation-profile-chart');
        const profile = () => page.evaluate(() => (window as FixtureWindow).elevationFixture?.profile());
        const expectProfile = async (theme: Theme) => {
            await expect.poll(profile).toMatchObject({
                axisColors: axisColors[theme],
                gridVisible: true,
                fillEnabled: true,
                fill: screenFill[theme],
            });
            const rendered = (await profile())!;
            expect(rendered.borderWidth).toBe(3);
            expect(rendered.stroke.stops.map(stop => stop.color)).toEqual(draftColors.screen);
            draftOffsets.forEach((offset, i) => expect(rendered.stroke.stops[i].offset).toBeCloseTo(offset, 10));
            return rendered;
        };
        await expect(chart).toBeVisible();
        await expectProfile(initialTheme);
        await page.evaluate(() => (window as FixtureWindow).elevationFixture!.toggleTheme());
        await expect(page.locator('html')).toHaveClass(newTheme);
        const beforeResize = await expectProfile(newTheme);
        await page.setViewportSize({ width: 1360, height: 720 });
        await expect.poll(async () => (await profile())?.plotWidth).toBeGreaterThan(beforeResize.plotWidth);
        await expectProfile(newTheme);
    });
}

test('anonymous print previews and downloads a metric SVG profile without settings', async ({ page }, testInfo) => {
    const rendererRequests: string[] = [];
    page.on('request', request => {
        if (/print_profile_pdf\.worker.*\.js$|\.wasm$/.test(request.url())) rendererRequests.push(request.url());
    });
    await page.addInitScript(() => { (window as FixtureWindow).fixtureNoSettings = true; });
    await openFixture(page, 'dark', true);
    const svg = page.locator('#paper #print-elevation-svg');
    await expect(svg).toBeVisible();
    await expect(page.locator('#paper')).toHaveCSS('background-color', 'rgb(255, 255, 255)');
    await expect(page.locator('#paper #elevation-profile-chart, #paper #waypoint-container')).toHaveCount(0);
    await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.complete && image.naturalWidth > 0)).toBe(true);
    expect(rendererRequests).toEqual([]);

    const gradients = () => svg.locator('linearGradient').evaluateAll((elements) => elements.map(el => ({
        x2: Number(el.getAttribute('x2')),
        stops: [...el.querySelectorAll('stop')].map(stop => ({
            color: stop.getAttribute('stop-color'),
            offset: Number(stop.getAttribute('offset')),
            alpha: Number(stop.getAttribute('stop-opacity') ?? 1),
        })),
    })));
    const [stroke, fill] = await gradients();
    expect(stroke.x2).toBeGreaterThan(0);
    expect(stroke.stops.map(stop => stop.color)).toEqual(draftColors.paper);
    draftOffsets.forEach((offset, i) => expect(stroke.stops[i].offset).toBeCloseTo(offset, 10));
    expect(fill.x2).toBe(stroke.x2);
    expect(fill.stops).toEqual(stroke.stops.map(stop => ({ ...stop, alpha: 0x22 / 255 })));
    await expect(svg.locator('.profile-axis')).toContainText('200 m');
    await expect(svg.locator('.profile-axis')).toContainText('0 km');
    await expect(svg.locator('.profile-axis line[stroke-dasharray="5 5"]')).toHaveCount(3);

    const exportPdf = async (name: string) => {
        const preview = await svg.evaluate(node => new XMLSerializer().serializeToString(node));
        const pending = page.waitForEvent('download');
        await page.getByRole('button', { name: 'Print!', exact: true }).click();
        const download = await pending;
        expect(download.suggestedFilename()).toBe('Fixture trail.pdf');
        expect(await page.evaluate(() => (window as FixtureWindow).elevationFixture!.sentProfile()?.svg)).toBe(preview);
        const path = testInfo.outputPath(`${name}.pdf`);
        await download.saveAs(path);
        const pdfBytes = await readFile(path);
        expect(pdfBytes.includes(Buffer.from('/Subtype /Form'))).toBe(true);
        const doc = await PDFDocument.load(pdfBytes);
        expect(doc.getPageCount()).toBe(1);
        expect(doc.getPage(0).getWidth()).toBeCloseTo(210 * 72 / 25.4);
        await writeFile(testInfo.outputPath(`${name}.svg`), preview);
    };
    await exportPdf('cold');
    expect(rendererRequests.filter(url => url.endsWith('.wasm'))).toHaveLength(1);

    await page.evaluate(() => (window as FixtureWindow).elevationFixture!.toggleTheme());
    await expect(page.locator('html')).toHaveClass('light');
    expect(await gradients()).toEqual([stroke, fill]);
    await page.locator('#paper').evaluate(paper => { paper.style.width = '24cm'; });
    await expect.poll(async () => (await gradients())[0].x2).toBeGreaterThan(stroke.x2);
    expect((await gradients())[0].stops).toEqual(stroke.stops);

    const updatedTrack = trail.expand.gpx_data.replace('<ele>440</ele>', '<ele>350</ele>');
    await page.evaluate(gpx => (window as FixtureWindow).elevationFixture!.setTrack(gpx), updatedTrack);
    await expect.poll(async () => (await gradients())[0].stops[2]?.color).toBe('#a62098');
    await exportPdf('warm-updated');
    expect(rendererRequests.filter(url => url.endsWith('.wasm'))).toHaveLength(1);
});

test('fits the full vector profile above the divider without moving the footer into the logo', async ({ page }) => {
    await page.addInitScript(() => {
        (window as FixtureWindow).fixtureLocation =
            'Fixture mountains / North ridge / Lower valley / West foothills / Southern plateau / High basin / Eastern spur / Upper pass';
    });
    await openFixture(page, 'light', true);
    const svg = page.locator('#print-elevation-svg');
    await expect(svg).toBeVisible();
    const bounds = (await svg.boundingBox())!;
    await expect.poll(() => page.locator('#qrcode').evaluate((img: HTMLImageElement) => img.naturalWidth)).toBeGreaterThan(0);

    const pending = page.waitForEvent('download');
    await page.getByRole('button', { name: 'Print!', exact: true }).click();
    const download = await pending;
    expect(await download.failure()).toBeNull();
    const placement = (await page.evaluate(() => (window as FixtureWindow).elevationFixture!.sentProfile()))!;
    expect(placement.widthMm).toBeLessThan(79.3);
    expect(placement.widthMm / placement.heightMm).toBeCloseTo(bounds.width / bounds.height, 4);

    const pdf = await PDFDocument.load(await readFile((await download.path())!));
    const firstPage = pdf.getPage(0);
    const toMm = (points: number) => points * 25.4 / 72;
    const width = toMm(firstPage.getWidth());
    const height = toMm(firstPage.getHeight());
    expect(placement.leftMm + placement.widthMm).toBeCloseTo(width - 8, 4);

    // Find the actual full-width, 8 mm inset separator in the downloaded PDF.
    const contents = firstPage.node.Contents();
    if (!(contents instanceof PDFArray)) throw new Error('Expected the base PDF and vector overlay streams');
    const operators = contents.asArray().map(ref => {
        const stream = pdf.context.lookup(ref);
        if (!(stream instanceof PDFRawStream)) throw new Error('Expected a PDF content stream');
        return Buffer.from(decodePDFRawStream(stream).decode()).toString('latin1');
    }).join('\n');
    const separators = [...operators.matchAll(/^([\d.]+) ([\d.]+) m\n([\d.]+) ([\d.]+) l\nS$/gm)].filter(
        ([, left, y0, right, y1]) => y0 === y1 && Math.abs(toMm(Number(left)) - 8) < 0.01 &&
            Math.abs(toMm(Number(right)) - (width - 8)) < 0.01,
    );
    expect(separators).toHaveLength(1);
    const separatorY = height - toMm(Number(separators[0][2]));
    expect(separatorY - (placement.topMm + placement.heightMm)).toBeCloseTo(5, 4);
    // The long location meets the logo horizontally; budget its 11 mm baseline
    // offset and 2 mm for descenders above the fixed 32 mm logo's top.
    expect(separatorY + 11 + 2).toBeCloseTo(height - 4 - 32 * 64 / 212, 4);
});

test('keeps the full distance and nonoverlapping labels in A4 and roomier Letter prints', async ({ page }) => {
    const gpx = gpxFor(Array.from({ length: 181 }, (_, i) =>
        `<trkpt lat="${46.5 + 0.0075 * i}" lon="${9.7 + 0.012 * Math.sin(i / 17)}"><ele>${Math.round(620 + 75 * Math.sin(i / 15))}</ele></trkpt>`,
    ).join(''));
    await page.addInitScript(gpx => {
        const fixture = window as FixtureWindow;
        fixture.fixtureGpx = gpx;
        fixture.fixtureStats = { distance: 150200, duration: 360000, elevation_gain: 10500, elevation_loss: 11400 };
    }, gpx);
    const svg = page.locator('#print-elevation-svg');
    const labels = svg.locator('.profile-axis text[text-anchor]');
    const portrait = ['0 km', '50 km', '150.27 km'];
    let releaseFont!: () => void;
    const fontGate = new Promise<void>(resolve => { releaseFont = resolve; });
    try {
        await openFixture(page, 'light', true, fontGate);
        await expect(labels).toHaveText(portrait);
        expect(await page.evaluate(() => document.fonts.check('12px IBMPlexSans'))).toBe(false);
    } finally {
        releaseFont();
    }
    await warmPrintAssets(page);
    expect(await page.evaluate(() => document.fonts.check('12px IBMPlexSans'))).toBe(true);
    await expect(labels).toHaveText(portrait);

    const expectExport = async (paperMm: number) => {
        const advances = await labels.evaluateAll(nodes => nodes.map(node => {
            const label = node as SVGTextElement;
            const advance = label.getComputedTextLength();
            const x = label.x.baseVal.getItem(0).value;
            const anchor = label.getAttribute('text-anchor');
            const left = x - (anchor === 'end' ? advance : anchor === 'middle' ? advance / 2 : 0);
            return { anchor, left, right: left + advance };
        }));
        expect(advances[0].anchor).toBe('start');
        expect(advances.at(-1)?.anchor).toBe('end');
        for (let i = 1; i < advances.length; i++) {
            expect(advances[i].left - advances[i - 1].right).toBeGreaterThan(1.9);
        }
        await expect.poll(() => page.locator('#qrcode').evaluate((img: HTMLImageElement) => img.naturalWidth)).toBeGreaterThan(0);
        const preview = await svg.evaluate(node => new XMLSerializer().serializeToString(node));
        const pending = page.waitForEvent('download');
        await page.getByRole('button', { name: 'Print!', exact: true }).click();
        const download = await pending;
        expect(await download.failure()).toBeNull();
        expect(await page.evaluate(() => (window as FixtureWindow).elevationFixture!.sentProfile()?.svg)).toBe(preview);
        const pdf = await PDFDocument.load(await readFile((await download.path())!));
        expect(pdf.getPage(0).getWidth() * 25.4 / 72).toBeCloseTo(paperMm, 4);
    };

    // Verify the loaded TTF separately from the SVG's actual hinted 12 px
    // advances, which Chromium may round per glyph at the small size.
    const fontAdvance = await page.evaluate(() => {
        const ctx = document.createElement('canvas').getContext('2d')!;
        ctx.font = '120px IBMPlexSans';
        return ctx.measureText('150.27 km').width / 10;
    });
    expect(fontAdvance).toBeCloseTo(58.896, 1);
    await expectExport(210);
    await page.locator('select').filter({ has: page.locator('option[value="letter"]') }).selectOption('letter');
    await page.locator('select').filter({ has: page.locator('option[value="landscape"]') }).selectOption('landscape');
    await expect(labels).toHaveText(['0 km', '20 km', '40 km', '60 km', '80 km', '100 km', '120 km', '150.27 km']);
    await expectExport(279.4);
    await page.locator('select').filter({ has: page.locator('option[value="a4"]') }).selectOption('a4');
    await page.locator('select').filter({ has: page.locator('option[value="portrait"]') }).selectOption('portrait');
    await expect(labels).toHaveText(portrait);
});

test('print can retry an unavailable lazy renderer', async ({ page }, testInfo) => {
    const downloads: string[] = [];
    page.on('download', download => downloads.push(download.suggestedFilename()));
    await openFixture(page, 'light', true);
    await expect(page.locator('#print-elevation-svg')).toBeVisible();
    await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.complete && image.naturalWidth > 0)).toBe(true);
    await page.route('**/*.wasm', route => route.fulfill({ status: 503 }), { times: 1 });
    const button = page.getByRole('button', { name: 'Print!', exact: true });
    const error = page.waitForEvent('console', message => message.type() === 'error' && message.text().includes('Could not load print profile asset'));
    await button.click();
    await error;
    await expectPrintErrorToast(page, profileError);
    await expect(button).toBeEnabled();
    expect(downloads).toEqual([]);

    const pending = page.waitForEvent('download');
    await button.click();
    const download = await pending;
    expect(await download.failure()).toBeNull();
    await download.saveAs(testInfo.outputPath('retry.pdf'));
});

test('print discards a trapped WASM instance and retries in the same worker', async ({ page }, testInfo) => {
    let wasmRequests = 0;
    const downloads: string[] = [];
    const isProfileWasm = (url: string) => /\/print_profile_krilla-.*\.wasm$/.test(url);
    page.on('request', request => { if (isProfileWasm(request.url())) wasmRequests++; });
    page.on('download', download => downloads.push(download.suggestedFilename()));
    await openFixture(page, 'light', true);
    await expect(page.locator('#print-elevation-svg')).toBeVisible();
    await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.complete && image.naturalWidth > 0)).toBe(true);

    // A real WASM module with memory(4 pages) and input_ptr(a, b) = 0.
    // The worker can write both inputs, but convert() executes `unreachable`.
    // This module will trap again if the worker mistakenly caches the instance.
    const trapWasm = Buffer.from('0061736d01000000'
        + '010b0260027f7f017f6000017f' + '0303020001' + '0503010004'
        + '072003066d656d6f7279020009696e7075745f707472000007636f6e766572740001'
        + '0a0a02040041000b0300000b', 'hex');
    await page.route(url => isProfileWasm(url.href), route => route.fulfill({
        contentType: 'application/wasm',
        body: trapWasm,
    }), { times: 1 });

    const button = page.getByRole('button', { name: 'Print!', exact: true });
    const dispatches = () => page.evaluate(() => (window as FixtureWindow).elevationFixture!.profileDispatches());
    const profileWorkers = () => page.workers().filter(worker => worker.url().includes('print_profile_pdf.worker'));
    const error = page.waitForEvent('console', message => message.type() === 'error' && message.text().includes('RuntimeError: unreachable'));
    await button.click();
    await error;
    await expectPrintErrorToast(page, profileError);
    await expect(button).toBeEnabled();
    expect(wasmRequests).toBe(1);
    expect(await dispatches()).toBe(1);
    expect(downloads).toEqual([]);
    expect(profileWorkers()).toHaveLength(1);
    const [worker] = profileWorkers();

    const pending = page.waitForEvent('download', { timeout: 10_000 });
    await button.click();
    const download = await pending;
    expect(await download.failure()).toBeNull();
    await expect(button).toBeEnabled();
    expect(wasmRequests).toBe(2);
    expect(await dispatches()).toBe(2);
    expect(downloads).toEqual(['Fixture trail.pdf']);
    expect(profileWorkers()).toEqual([worker]);
    const path = testInfo.outputPath('after-trap.pdf');
    await download.saveAs(path);
    expect((await readFile(path)).includes(Buffer.from('/Subtype /Form'))).toBe(true);
});

for (const dense of [false, true]) {
    test(`print spans malformed ${dense ? 'dense' : 'ordinary'} GPX elevations and embeds the mounted SVG`, async ({ page }, testInfo) => {
        const count = dense ? 18_000 : 12;
        const gpx = dense
            ? gpxFor(Array.from({ length: count }, (_, i) =>
                `<trkpt lat="${47 + i / 200_000}" lon="${8 + i / 70_000}"><ele>${i === 0 || i === 207 || i === count - 1
                    ? 'not a number' : 300 + 100 * Math.sin(i / 200)}</ele></trkpt>`).join(''))
            : gpxFor(track.replace('<ele>440</ele>', '<ele>not a number</ele>'));
        const requests: string[] = [];
        page.on('request', request => {
            if (/print_profile_pdf\.worker.*\.js$|\.wasm$/.test(request.url())) requests.push(request.url());
        });
        await page.addInitScript(({ gpx, dense }) => {
            const fixture = window as FixtureWindow;
            fixture.fixtureGpx = gpx;
            fixture.fixtureUnit = dense ? 'imperial' : 'metric';
        }, { gpx, dense });
        await openFixture(page, 'light', true);
        const svg = page.locator('#print-elevation-svg');
        await expect(svg).toBeVisible();
        await expect(page.getByRole('alert')).toHaveCount(0);
        const measuredWidth = () => svg.evaluate(node => Number(node.getAttribute('viewBox')!.split(' ')[2]));
        const verifyProjection = async (width: number) => {
            const expected = await page.evaluate(({ gpx, width }) =>
                (window as FixtureWindow).elevationFixture!.projectedPaths(gpx, width), { gpx, width });
            const stroke = svg.locator('#print-profile-stroke');
            await expect(stroke).toHaveAttribute('d', expected.stroke);
            await expect(svg.locator('#print-profile-fill')).toHaveAttribute('d', expected.fill);
            expect(expected.valid).toBe(dense ? count - 51 : count - 1);
            expect(expected.stroke.match(/M/g)).toHaveLength(1);
            expect(expected.stroke).not.toMatch(/NaN|Infinity/);
            expect(expected.fill).not.toMatch(/NaN|Infinity/);
            if (dense) {
                expect(expected.selected).toBeLessThan(expected.valid);
                expect(expected.selected).toBeLessThanOrEqual(24_574);
                const coords = expected.stroke.match(/-?[\d.]+/g)!.map(Number);
                expect(coords[0]).toBeCloseTo(expected.firstX, 3);
                expect(coords.at(-2)).toBeCloseTo(expected.lastX, 3);
                expect(coords[0]).toBeGreaterThan(0);
                expect(coords.at(-2)).toBeLessThan(expected.plotWidth);
            } else {
                expect(expected.selected).toBe(expected.valid);
            }
        };
        const width = await measuredWidth();
        await verifyProjection(width);
        if (dense) {
            await page.locator('select').filter({ has: page.locator('option[value="letter"]') }).selectOption('letter');
            await page.locator('select').filter({ has: page.locator('option[value="landscape"]') }).selectOption('landscape');
            await expect.poll(measuredWidth).toBeGreaterThan(width);
            await verifyProjection(await measuredWidth());
            await expect(svg.locator('.profile-axis')).toContainText(' mi');
            await expect(svg.locator('.profile-axis')).toContainText(' ft');
        }
        expect(requests).toEqual([]);
        await expect.poll(() => page.locator('#qrcode').evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth > 0)).toBe(true);
        const preview = await svg.evaluate(node => new XMLSerializer().serializeToString(node));
        const pending = page.waitForEvent('download');
        await page.getByRole('button', { name: 'Print!', exact: true }).click();
        const download = await pending;
        expect(await download.failure()).toBeNull();
        expect(await page.evaluate(() => (window as FixtureWindow).elevationFixture!.sentProfile()?.svg)).toBe(preview);
        const path = testInfo.outputPath('spans-elevation-gaps.pdf');
        await download.saveAs(path);
        await writeFile(testInfo.outputPath('spans-elevation-gaps.svg'), preview);
        const bytes = await readFile(path);
        expect(bytes.includes(Buffer.from('/Subtype /Form'))).toBe(true);
        const pdf = await PDFDocument.load(bytes);
        expect(pdf.getPage(0).getWidth()).toBeCloseTo((dense ? 279.4 : 210) * 72 / 25.4);
    });
}

test('print blocks an unusable profile but allows trackless and stationary trails', async ({ page }) => {
    const allBad = gpxFor(track.replace(/<ele>\d+<\/ele>/g, '<ele>not a number</ele>'));
    await page.addInitScript(gpx => { (window as FixtureWindow).fixtureGpx = gpx; }, allBad);
    await openFixture(page, 'dark', true);
    const alert = page.getByRole('alert');
    const button = page.getByRole('button', { name: 'Print!', exact: true });
    await expect(alert).toHaveText(profileError);
    await expect(button).toBeDisabled();
    await expect(page.locator('#print-elevation-svg')).toHaveCount(0);

    const stationary = gpxFor(track.replace(/lat="[^"]*" lon="[^"]*"/g, 'lat="47" lon="8"'));
    for (const gpx of ['', stationary]) {
        await page.evaluate(gpx => (window as FixtureWindow).elevationFixture!.setTrack(gpx), gpx);
        await expect(alert).toHaveCount(0);
        await expect(page.locator('#print-elevation-svg')).toHaveCount(0);
        await expect(button).toBeEnabled();
        await expect.poll(() => page.locator('#qrcode').evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth > 0)).toBe(true);
        const pending = page.waitForEvent('download');
        await button.click();
        const download = await pending;
        expect(await download.failure()).toBeNull();
        expect((await readFile((await download.path())!)).includes(Buffer.from('/Subtype /Form'))).toBe(false);
    }
    expect(await page.evaluate(() => (window as FixtureWindow).elevationFixture!.profileDispatches())).toBe(0);
    expect(page.workers().some(worker => worker.url().includes('print_profile_pdf.worker'))).toBe(false);
});

test('print does not save a map-only PDF when the profile SVG cannot be snapshotted', async ({ page }) => {
    const downloads: string[] = [];
    page.on('download', download => downloads.push(download.suggestedFilename()));
    await openFixture(page, 'light', true);
    const svg = page.locator('#print-elevation-svg');
    await expect(svg).toBeVisible();
    await expect.poll(() => page.locator('#qrcode').evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth > 0)).toBe(true);
    await svg.evaluate(node => { (node as SVGSVGElement).style.display = 'none'; });
    const error = page.waitForEvent('console', message => message.type() === 'error' && message.text().includes('Invalid print elevation profile dimensions'));
    const button = page.getByRole('button', { name: 'Print!', exact: true });
    await button.click();
    await error;
    await expectPrintErrorToast(page, profileError);
    await expect(button).toBeEnabled();
    expect(downloads).toEqual([]);
    expect(await page.evaluate(() => (window as FixtureWindow).elevationFixture!.profileDispatches())).toBe(0);
});

test('a map capture failure still reports a map error', async ({ page }) => {
    const downloads: string[] = [];
    page.on('download', download => downloads.push(download.suggestedFilename()));
    await openFixture(page, 'light', true);
    await expect(page.locator('#print-elevation-svg')).toBeVisible();
    const mapCanvas = page.locator('#paper .maplibregl-canvas');
    await mapCanvas.evaluate((canvas: HTMLCanvasElement) => {
        canvas.toDataURL = () => { throw new Error('Forced map capture failure'); };
    });
    // The capture helper handles individual canvas failures and throws once neither frame is usable.
    const error = page.waitForEvent('console', message => message.type() === 'error' && message.text().includes('The print map did not render an image'));
    const button = page.getByRole('button', { name: 'Print!', exact: true });
    await button.click();
    await error;
    await expectPrintErrorToast(page, mapError);
    await expect(button).toBeEnabled();
    expect(downloads).toEqual([]);
    const dispatches = () => page.evaluate(() => (window as FixtureWindow).elevationFixture!.profileDispatches());
    expect(await dispatches()).toBe(0);

    await mapCanvas.evaluate(canvas => { Reflect.deleteProperty(canvas, 'toDataURL'); });
    await expect.poll(() => page.locator('#qrcode').evaluate((img: HTMLImageElement) => img.naturalWidth)).toBeGreaterThan(0);
    const pending = page.waitForEvent('download');
    await button.click();
    const download = await pending;
    expect(await download.failure()).toBeNull();
    expect(downloads).toEqual(['Fixture trail.pdf']);
    expect(await dispatches()).toBe(1);
});
