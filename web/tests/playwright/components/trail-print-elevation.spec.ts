import { expect, test, type Page } from '@playwright/test';
import { svelte, vitePreprocess } from '@sveltejs/vite-plugin-svelte';
import tailwindcss from '@tailwindcss/vite';
import { readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { build } from 'vite';
import { readJsPdf } from '../../jspdf-fixture-reader';

const root = fileURLToPath(new URL('../../../', import.meta.url));
const origin = 'https://print-elevation.test';
// Around 375 m between points; the 130 m steps reach the steepest gradient bin.
const track = [140, 160, 180, 310, 440, 570, 700, 700, 620, 575, 505, 435]
    .map((elevation, i) => `<trkpt lat="${47 + i / 500}" lon="${8 + i / 250}"><ele>${elevation}</ele></trkpt>`)
    .join('');
const trail = {
    id: 'trail0000000001', name: 'Fixture trail', location: 'Fixture valley',
    lat: 47, lon: 8, distance: 4200, duration: 3600, elevation_gain: 560, elevation_loss: 265,
    description: '<p>Fixture optional description on page two.</p>',
    expand: { gpx_data: `<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>${track}</trkseg></trk></gpx>` },
};
const longTrack = [420, 600, 1380, 900, 2040, 1350, 2540, 2100, 1380, 950, 680, 426]
    .map((elevation, i) => `<trkpt lat="${47 + i / 500}" lon="${8 + i * .1345}"><ele>${elevation}</ele></trkpt>`)
    .join('');
const longTrail = {
    ...trail,
    name: 'Long ridge traverse', location: 'Fixture mountains',
    distance: 112_170, duration: 9 * 3600 + 11 * 60, elevation_gain: 3599, elevation_loss: 3593,
    expand: { gpx_data: trail.expand.gpx_data.replace(track, longTrack) },
};
const waypoint = { id: 'fixture-waypoint', name: 'Fixture viewpoint', lat: 47.01, lon: 8.02, icon: 'binoculars' };
const narrowTrail = {
    ...trail,
    expand: {
        gpx_data: trail.expand.gpx_data.replace(/<ele>(\d+)<\/ele>/g, (_, n) =>
            `<ele>${Math.round(750 + (Number(n) - 140) * 300 / 560)}</ele>`),
        waypoints_via_trail: [waypoint],
    },
};

function denseTrack(count: number) {
    const peak = Math.floor(count * .307), valley = Math.floor(count * .712);
    const repeat = Math.floor(count * .53), repeatEnd = repeat + 34;
    const bump = (i: number, center: number) => Math.max(0, 1 - Math.abs(i - center) / 14);
    const points = Array.from({ length: count }, (_, i) => {
        const t = i / (count - 1);
        // Include GPS gaps and repeated coordinates with changing elevation.
        const progress = (Math.min(i, repeat) + Math.max(0, i - repeatEnd)) / (count - 1);
        const lat = 47 + .007 * Math.sin(8 * progress);
        const lon = 8 + progress * .17 + (i >= repeat ? .007 : 0) + (i > repeatEnd ? .003 : 0);
        const elevation = 450 + 105 * Math.sin(15 * t) + 55 * Math.sin(46 * t) + 15 * Math.sin(233 * t)
            + 420 * bump(i, peak) - 530 * bump(i, valley) + 160 * bump(i, repeat + 1);
        return `<trkpt lat="${lat.toFixed(9)}" lon="${lon.toFixed(9)}"><ele>${elevation.toFixed(3)}</ele></trkpt>`;
    });
    // The loader spreads each segment's timestamps into push(). Stay below
    // the browser's argument limit without dropping any points.
    const segments = [];
    for (let i = 0; i < count; i += 25_000) {
        segments.push(`<trkseg>${points.slice(i, i + 25_000).join('')}</trkseg>`);
    }
    return `<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><trk>${segments.join('')}</trk></gpx>`;
}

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
                    export const page = { url, data: { settings: { unit: url.searchParams.get('unit') ?? 'metric' } } };
                `;
                if (id === '\0$app/env') return 'export const browser = true;';
                if (id === '\0fixture:trail') return `
                    import { writable } from 'svelte/store';
                    const params = new URL(location.href).searchParams;
                    const fixture = params.has('longTrail') ? ${JSON.stringify(longTrail)}
                        : params.has('narrowTrail') ? ${JSON.stringify(narrowTrail)}
                        : ${JSON.stringify(trail)};
                    if (params.has('noTrack')) delete fixture.expand.gpx_data;
                    if (params.has('wideLocation')) {
                        fixture.location = 'Fixture mountains / North ridge / Lower valley / West foothills / Southern plateau / High basin / Eastern spur / Upper pass';
                    }
                    export const trail = writable(fixture);
                `;
                if (id === '\0fixture:entry') return `
                    import { mount, tick, unmount } from 'svelte';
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

                    const target = document.getElementById('fixture');
                    const showScreen = () => {
                        const data = get(trail);
                        return mount(Map, { target, props: { trails: [data], waypoints: data.expand.waypoints_via_trail } });
                    };
                    const showPrint = () => mount(Print, { target });
                    const view = location.pathname.endsWith('/print') ? showPrint() : showScreen();
                    window.elevationFixture = {
                        async navigateToPrint() {
                            await unmount(view);
                            history.pushState(null, '', location.pathname + '/print' + location.search);
                            showPrint();
                        },
                        async toggleTheme() { toggleTheme(); await tick(); },
                        setTrack(gpx_data) {
                            trail.update(data => ({ ...data, expand: { ...data.expand, gpx_data } }));
                        },
                        profile() {
                            const chart = Chart.getChart('elevation-profile-chart');
                            const meta = chart?.getDatasetMeta(0);
                            const options = meta?.dataset?.options;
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
                                defaultFontSize: Chart.defaults.font.size,
                                gridVisible: y.grid.display,
                                grade: 100 * (data[4] - data[3]) / (1000 * (labels[4] - labels[3])),
                                plotWidth: chart.chartArea.width,
                                borderWidth: options.borderWidth,
                                pointCount: meta.data.length,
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
                        geometry() {
                            const chart = Chart.getChart('elevation-profile-chart');
                            const line = chart?.getDatasetMeta(0).dataset;
                            if (!line?.points.length) return;
                            const { ctx, currentDevicePixelRatio: dpr } = chart;
                            const { width, height } = chart.canvas.getBoundingClientRect();
                            // Ask the line element which path it actually passes to Path2D.
                            const curve = [];
                            line.path({
                                moveTo: (...coords) => curve.push({ op: 'm', coords }),
                                lineTo: (...coords) => curve.push({ op: 'l', coords }),
                                bezierCurveTo: (...coords) => curve.push({ op: 'c', coords }),
                            });

                            // Observe the real Canvas scale drawing independently of the export.
                            const grid = [], labels = [], undo = [];
                            let path = [];
                            const observe = (method, record) => {
                                const actual = ctx[method];
                                ctx[method] = function (...args) {
                                    record(...args);
                                    return actual.apply(ctx, args);
                                };
                                undo.push(() => { delete ctx[method]; });
                            };
                            observe('beginPath', () => { path = []; });
                            observe('moveTo', (x, y) => path.push([x, y]));
                            observe('lineTo', (x, y) => path.push([x, y]));
                            observe('stroke', (shape) => {
                                if (!shape && path.length === 2) grid.push({
                                    points: path.flat(), dash: ctx.getLineDash(), width: ctx.lineWidth,
                                });
                            });
                            observe('fillText', (text, x, y) => {
                                const transform = ctx.getTransform();
                                const metrics = ctx.measureText(text);
                                const align = ctx.textAlign === 'center' ? .5 : ctx.textAlign === 'right' ? 1 : 0;
                                labels.push({
                                    text: String(text),
                                    x: x + transform.e / dpr - align * metrics.width,
                                    y: y + transform.f / dpr - metrics.alphabeticBaseline,
                                    fontSize: Number(ctx.font.match(/([\\d.]+)px/)[1]),
                                });
                            });
                            try { chart.draw(); } finally { undo.forEach(restore => restore()); }
                            return { curve, grid, labels, width: chart.width, height: chart.height,
                                aspectRatio: Math.trunc(height) / Math.trunc(width), base: chart.scales.y.getBasePixel(),
                                plotTop: chart.chartArea.top, stroke: gradients.get(line.options.borderColor) };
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
    defaultFontSize: number;
    gridVisible: boolean;
    grade: number;
    plotWidth: number;
    borderWidth: number;
    pointCount: number;
};
type RenderedGeometry = {
    curve: { op: string; coords: number[] }[];
    grid: { points: number[]; dash: number[]; width: number }[];
    labels: { text: string; x: number; y: number; fontSize: number }[];
    width: number;
    height: number;
    aspectRatio: number;
    base: number;
    plotTop: number;
    stroke: Gradient;
};
type FixtureWindow = Window & {
    elevationFixture?: {
        navigateToPrint: () => Promise<void>;
        toggleTheme: () => Promise<void>;
        setTrack: (gpx: string) => void;
        profile: () => RenderedProfile | undefined;
        fillPixels: () => { stroke: number[]; interior: number[][] }[];
        geometry: () => RenderedGeometry | undefined;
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

const profileWidthMm = 79.3;
const pointsPerMm = 72 / 25.4;
const numbers = (text: string) => text.trim() ? text.trim().split(/\s+/).map(Number) : [];
async function previewGeometry(page: Page): Promise<RenderedGeometry | undefined> {
    // Send a string instead of a separate Playwright descriptor for every point.
    const geometry = await page.evaluate(() => {
        const geometry = (window as FixtureWindow).elevationFixture?.geometry();
        return geometry && JSON.stringify(geometry);
    });
    return geometry === undefined ? undefined : JSON.parse(geometry);
}

async function replaceTrack(page: Page, gpx: string, count: number) {
    await page.evaluate(data => (window as FixtureWindow).elevationFixture!.setTrack(data), gpx);
    await expect.poll(() => page.evaluate(() => (window as FixtureWindow).elevationFixture?.profile()?.pointCount),
        { timeout: 20_000 }).toBe(count);
}

async function downloadPdf(page: Page, file: string, print = () => page.getByRole('button', { name: 'Print!', exact: true }).click()) {
    await expect(page.locator('#paper .maplibregl-canvas')).toBeVisible();
    await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.complete && image.naturalWidth > 0)).toBe(true);
    const chart = page.locator('#paper #elevation-profile-chart');
    if (await chart.count()) {
        // The other images (in particular the map canvas) still use their existing path.
        await chart.evaluate((canvas: HTMLCanvasElement) => {
            canvas.toDataURL = () => { throw new Error('Profile canvas must not be rasterized for PDF'); };
        });
    }
    const download = page.waitForEvent('download');
    await print();
    await (await download).saveAs(file);
    const pdf = readJsPdf(await readFile(file));
    for (const { filter } of pdf.pageStreams) expect(filter).toBe('FlateDecode');
    return pdf;
}

function expectExistingImages(pdf: ReturnType<typeof readJsPdf>) {
    const { content, page } = pdf.pageStreams[0];
    const ids = [...content.matchAll(/^\/(I\d+) Do$/gm)].map(([, id]) => id);
    expect(ids).toHaveLength(3); // Map, QR code and Wanderer logo only.
    const resources = pdf.get(pdf.reference(page, 'Resources'));
    const header = (body: string) => {
        const end = body.indexOf('\nstream\n');
        return end === -1 ? body : body.slice(0, end);
    };
    const images = ids.map(name => header(pdf.get(pdf.reference(resources, name))));
    expect(images[2]).toMatch(/\/Width 212\n\/Height 64/);
    const masks = images.filter(image => image.includes('/SMask'))
        .map(image => header(pdf.get(pdf.reference(image, 'SMask'))));
    for (const image of [...images, ...masks]) {
        expect(image).toMatch(/\/Subtype \/Image\b/);
        expect(image).not.toContain('/Filter'); // Keep the draft PNG embedding, not jsPDF's SLOW default.
    }
    expect([...pdf.objects.values()].filter(body => /\/Subtype \/Image\b/.test(header(body)))).toHaveLength(3 + masks.length);
    return resources;
}

function expectPageLayout(pdf: ReturnType<typeof readJsPdf>) {
    const { content, page } = pdf.pageStreams[0];
    const [, , pageWidth, pageHeight] = numbers(page.match(/\/MediaBox \[([^\]]+)\]/)![1]);
    const widthMm = pageWidth / pointsPerMm;
    const heightMm = pageHeight / pointsPerMm;
    const imageMatrix = (name: string) =>
        numbers(content.match(new RegExp(`^([-\\d. ]+) cm\n/${name} Do$`, 'm'))![1]).map(p => p / pointsPerMm);
    const mapHeight = imageMatrix('I0')[3];
    const [qrWidth, , , qrHeight, qrLeft, qrBottom] = imageMatrix('I1');
    const [logoWidth, , , logoHeight, logoLeft, logoBottom] = imageMatrix('I2');
    expect([qrWidth, qrHeight, qrLeft]).toEqual([24, 24, 8]);
    expect(heightMm - qrBottom - qrHeight).toBeCloseTo(mapHeight + 11, 8);
    expect(logoWidth).toBeCloseTo(32, 8);
    expect(logoLeft + logoWidth).toBeCloseTo(widthMm - 8, 8);
    expect(logoBottom).toBeCloseTo(4, 8);

    const separator = /^([-\d.]+) ([-\d.]+) m\n([-\d.]+) \2 l\nS\n(?=BT\n)/m.exec(content)!;
    expect(Number(separator[1]) / pointsPerMm).toBeCloseTo(8, 8);
    expect(Number(separator[3]) / pointsPerMm).toBeCloseTo(widthMm - 8, 8);
    const separatorY = heightMm - Number(separator[2]) / pointsPerMm;
    expect(separatorY - (heightMm - qrBottom)).toBeGreaterThanOrEqual(3.99);

    // Use the native text positions and advances from jsPDF's embedded fonts.
    const resources = pdf.get(pdf.reference(page, 'Resources'));
    const textRuns = (stream: string) => [...stream.matchAll(
        /^BT\n\/(F\d+) ([-\d.]+) Tf\n[^\n]+\n[^\n]+\n([-\d.]+) ([-\d.]+) Td\n<([0-9a-f]+)> Tj\nET$/gim,
    )].map(([, name, size, x, y, glyphs]) => {
        const font = pdf.get(pdf.reference(resources, name));
        const cid = pdf.get(Number(font.match(/\/DescendantFonts \[(\d+) 0 R\]/)![1]));
        const advances = new Map([...cid.matchAll(/(\d+) \[([\d.]+)\]/g)]
            .map(([, code, advance]) => [Number(code), Number(advance)]));
        const ems = glyphs.match(/.{4}/g)!.reduce((sum, glyph) => sum + advances.get(parseInt(glyph, 16))! / 1000, 0);
        return { x: Number(x) / pointsPerMm, y: heightMm - Number(y) / pointsPerMm,
            right: (Number(x) + Number(size) * ems) / pointsPerMm, fontSize: Number(size) };
    });
    const footer = textRuns(content.slice(separator.index + separator[0].length));
    expect(footer).toHaveLength(3);
    const [title, pin, location] = footer;
    const logoTop = heightMm - logoBottom - logoHeight;
    expect(title.x).toBeCloseTo(8, 8);
    expect(title.y - separatorY).toBeCloseTo(6, 8);
    expect(location.x).toBeCloseTo(12, 8);
    expect(location.y - title.y).toBeCloseTo(5, 8);
    expect(location.y).toBeCloseTo(pin.y, 8);
    for (const text of [title, location]) {
        expect(text.right).toBeLessThan(widthMm - 8);
        expect(text.y - text.fontSize / pointsPerMm).toBeGreaterThan(separatorY);
        expect(text.y + 1).toBeLessThan(heightMm - 4); // descenders and bottom margin
        if (text.right > logoLeft) expect(text.y + 1).toBeLessThan(logoTop);
    }
    return { widthMm, heightMm, mapHeight, separatorY, textRuns, location, logoLeft };
}

function expectProfilePlacement(pdf: ReturnType<typeof readJsPdf>, preview: RenderedGeometry) {
    const layout = expectPageLayout(pdf);
    const { content } = pdf.pageStreams[0];
    const plotPrefix = / cm\nq\n([-\d. ]+) re\nW\nn\n/.exec(content)!;
    const [left, top, width, height] = numbers(plotPrefix[1]);
    expect(left + width).toBeCloseTo(layout.widthMm - 8, 8);
    expect(top).toBeCloseTo(layout.mapHeight + 6, 8);
    expect(width).toBeGreaterThan(0);
    expect(width).toBeLessThanOrEqual(profileWidthMm);
    expect(height).toBeCloseTo(width * preview.aspectRatio, 8);
    expect(layout.separatorY - (top + height)).toBeGreaterThan(4.9);

    const leftColumn = content.slice(content.indexOf('/I1 Do'), plotPrefix.index);
    const runs = layout.textRuns(leftColumn);
    expect(runs.length).toBeGreaterThanOrEqual(9); // stats + scale, with optional ruler labels
    for (const run of runs) {
        expect(run.fontSize).toBe(9);
        expect(left - run.right).toBeGreaterThan(3.9);
    }
    const ruler = [...leftColumn.matchAll(/^([-\d.]+) [-\d.]+ ([-\d.]+) [-\d.]+ re\nB$/gm)];
    for (const [, x, w] of ruler) expect(left - (+x + +w) / pointsPerMm).toBeGreaterThan(3.9);
    return { ...layout, left, top, width, height, plot: content.slice(plotPrefix.index) };
}

const axisTicks = (preview: RenderedGeometry, unit: string) =>
    preview.labels.filter(label => label.text.endsWith(` ${unit}`));

function elevationTicks(preview: RenderedGeometry, unit: string) {
    // Elevation gridlines are dashed and horizontal, not short distance ticks
    // or either of the solid axis borders.
    const lines = preview.grid.filter(({ points: [x1, y1, x2, y2], dash }) =>
        y1 === y2 && x1 !== x2 && dash.length > 0);
    const ticks = axisTicks(preview, unit);
    expect(lines).toHaveLength(ticks.length);
    return ticks.map(({ text }) => text);
}

function expectAxisFont(preview: RenderedGeometry, units: [string, string], size: number) {
    for (const unit of units) {
        const ticks = axisTicks(preview, unit);
        expect(ticks.length).toBeGreaterThan(0);
        for (const { fontSize } of ticks) expect(fontSize).toBe(size);
    }
}

function expectVectorProfile(pdf: ReturnType<typeof readJsPdf>, preview: RenderedGeometry, units: [string, string], tickFontSize = 10) {
    expect(elevationTicks(preview, units[1]).length).toBeLessThanOrEqual(3);
    const resources = expectExistingImages(pdf);
    expect(pdf.version).toBe('1.4');
    expect(pdf.pageStreams).toHaveLength(1);
    const { left, top, width, height, widthMm, heightMm, separatorY, plot } = expectProfilePlacement(pdf, preview);
    const sx = width / preview.width;
    const sy = height / preview.height;
    const x = (px: number) => left + px * sx;
    const y = (px: number) => top + px * sy;
    const expectCoords = (actual: number[], expected: number[]) => {
        expect(actual).toHaveLength(expected.length);
        // Canvas transform readback can use float32; 0.0001 mm is still well
        // below one pixel even at high printer resolutions.
        actual.forEach((value, i) => expect(value).toBeCloseTo(expected[i], 4));
    };

    const shadeId = pdf.reference(resources, 'ElevationShading');
    const shading = pdf.get(shadeId);
    expect(shading).toContain('/ShadingType 2 /ColorSpace /DeviceRGB');
    expect(shading).toContain('/Extend [true true]');
    expect(shading).toContain('/Function << /FunctionType 3');
    const pattern = pdf.get(pdf.reference(resources, 'ElevationStroke'));
    expect(pattern).toContain(`/PatternType 2 /Shading ${shadeId} 0 R`);
    expectCoords(numbers(pattern.match(/\/Matrix \[([^\]]+)\]/)![1]), [pointsPerMm, 0, 0, -pointsPerMm, 0, heightMm * pointsPerMm]);
    const stops = preview.stroke.stops;
    expectCoords(numbers(shading.match(/\/Coords \[([^\]]+)\]/)![1]), [x(preview.stroke.axis[0]), 0, x(preview.stroke.axis[2]), 0]);
    const offsets = [...new Set([0, ...stops.map(stop => stop.offset), 1])];
    expect(numbers(shading.match(/\/Bounds \[([^\]]*)\]/)![1])).toEqual(offsets.slice(1, -1));
    const rgb = (hex: string) => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16) / 255);
    const intervalColors = [...shading.matchAll(/\/C0 \[([^\]]+)\] \/C1 \[([^\]]+)\]/g)];
    expect(intervalColors).toHaveLength(offsets.length - 1);
    intervalColors.forEach(([, from, to], i) => {
        const start = stops.findLast(stop => stop.offset === offsets[i])!;
        const end = stops.find(stop => stop.offset === offsets[i + 1]) ?? stops.at(-1)!;
        expect(numbers(from)).toEqual(rgb(start.color));
        expect(numbers(to)).toEqual(rgb(end.color));
    });

    const fillEnd = plot.indexOf('\nh\nW\nn\n/ElevationShading sh');
    const fillStart = plot.lastIndexOf('\nq\n', fillEnd);
    const fill = /^\nq\n\/(\w+) gs\n[-\d. ]+ re\nW\nn\n/.exec(plot.slice(fillStart, fillEnd));
    if (!fill) throw new Error('Missing clipped elevation fill');
    const alpha = pdf.get(pdf.reference(resources, fill[1]));
    expect(Number(alpha.match(/\/ca ([\d.]+)/)![1])).toBe(0x22 / 255);

    const strokeStyle = '0 J\n0 j\n10 M\n[] 0 d\n/Pattern CS\n/ElevationStroke SCN\n';
    const styleStart = plot.indexOf(`\n${strokeStyle}`, fillEnd);
    if (styleStart < 0) throw new Error('Missing elevation stroke with miter joins and limit 10');
    const strokeStart = styleStart + 1 + strokeStyle.length;
    const strokeEnd = plot.indexOf('\nS\n', strokeStart);
    if (strokeEnd < 0) throw new Error('Missing elevation stroke operator');
    const strokePath = plot.slice(strokeStart, strokeEnd);
    const commands = strokePath.split('\n');
    expect(preview.curve.some(({ op }) => op === 'c')).toBe(true);
    expect(commands.length).toBe(preview.curve.length);
    // Compare every original Chart.js operator and coordinate. Allow only
    // the existing five-decimal mm quantization, not curve simplification.
    for (const [i, { op, coords }] of preview.curve.entries()) {
        const command = commands[i];
        const actual = numbers(command.slice(0, -2));
        if (!command.endsWith(` ${op}`) || actual.length !== coords.length) {
            throw new Error(`Elevation path operator changed at command ${i}`);
        }
        for (const [j, p] of coords.entries()) {
            const expected = j % 2 ? y(p) : x(p);
            if (!(Math.abs(actual[j] - expected) <= 0.00000501)) {
                throw new Error(`Elevation path coordinate changed at command ${i}, operand ${j}: ${actual[j]} vs ${expected}`);
            }
        }
    }
    const fillPath = plot.slice(fillStart + fill[0].length, fillEnd);
    const closure = /^\n([-\d. ]+) l\n([-\d. ]+) l$/.exec(fillPath.slice(strokePath.length));
    if (!fillPath.startsWith(strokePath) || !closure) throw new Error('Elevation fill did not replay the exact stroke path');
    expectCoords(numbers(closure[1]), [x(preview.curve.at(-1)!.coords.at(-2)!), y(preview.base)]);
    expectCoords(numbers(closure[2]), [x(preview.curve[0].coords[0]), y(preview.base)]);

    const axis = plot.slice(0, plot.indexOf('/ElevationShading sh'));
    const grid = [...axis.matchAll(/^([-\d.]+) w\n0 J\n0 j\n10 M\n\[([^\]]*)\] [\d.]+ d\n[^\n]+ RG\n([-\d. ]+) m\n([-\d. ]+) l\nS$/gm)];
    expect(grid).toHaveLength(preview.grid.length);
    grid.forEach(([, width, dash, from, to], i) => {
        const line = preview.grid[i];
        const vertical = line.points[0] === line.points[2];
        expectCoords([...numbers(from), ...numbers(to)], line.points.map((p, j) => j % 2 ? y(p) : x(p)));
        expect(Number(width)).toBeCloseTo(line.width * (vertical ? sx : sy), 7);
        expectCoords(numbers(dash), line.dash.map(d => d * (vertical ? sy : sx)));
    });
    const labels = [...axis.matchAll(/\/F\d+ ([-\d.]+) Tf\n[^]*?^([-\d. ]+) Tm\n\(([^)]+)\) Tj$/gm)];
    expect(labels.map(([, , , text]) => text)).toEqual(preview.labels.map(label => label.text));
    expectAxisFont(preview, units, tickFontSize);
    labels.forEach(([, fontSize, matrix], i) => {
        const label = preview.labels[i];
        const coords = numbers(matrix);
        expectCoords(coords, [1, 0, 0, -1, x(label.x), y(label.y)]);
        expect(Number(fontSize)).toBeCloseTo(tickFontSize * sy, 7);
        expect(separatorY - (coords[5] + Number(fontSize) / 4)).toBeGreaterThan(4.9);
    });
    return { widthMm, heightMm, profileWidth: width };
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
                    defaultFontSize: 12,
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
                const png = await chart.evaluate((canvas: HTMLCanvasElement) => canvas.toDataURL());
                await writeFile(testInfo.outputPath('preview-chart.png'), Buffer.from(png.split(',')[1], 'base64'));
                const preview = (await previewGeometry(page))!;
                const pdf = await downloadPdf(page, testInfo.outputPath('trail.pdf'));
                expect(expectVectorProfile(pdf, preview, ['km', 'm']).profileWidth).toBeCloseTo(profileWidthMm, 8);
            } else {
                expectAxisFont((await previewGeometry(page))!, ['km', 'm'], 12);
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

test('keeps chart waypoints on screen and map waypoints in print', async ({ page }, testInfo) => {
    await openFixture(page, 'light', false, '?narrowTrail');
    const chartWaypoint = page.locator('#waypoint-container .wp-marker');
    await expect(chartWaypoint).toBeVisible();
    await expect(chartWaypoint.locator('[data-title]')).toHaveAttribute('data-title', waypoint.name);
    // A taller ordinary chart still uses all of its automatic elevation ticks.
    await page.locator('#fixture').evaluate(fixture => { fixture.style.height = '1000px'; });
    await expect.poll(async () => (await previewGeometry(page))?.height).toBe(300);
    expect(elevationTicks((await previewGeometry(page))!, 'm')).toEqual([
        '750 m', '800 m', '850 m', '900 m', '950 m', '1000 m', '1050 m',
    ]);

    // Use the same document, as with in-app navigation.
    await page.evaluate(() => (window as FixtureWindow).elevationFixture!.navigateToPrint());
    await expect.poll(() => previewGeometry(page)).toBeDefined();
    const mapWaypoint = page.locator(`#paper .maplibregl-marker#${waypoint.id}`);
    await expect(mapWaypoint).toBeVisible();
    const mapMarkers = page.locator('#paper .maplibregl-marker:not(#elevation-marker)');
    await expect(mapMarkers).toHaveCount(3); // Start, finish and the waypoint.
    await expect(chartWaypoint).toHaveCount(0);
    const checkbox = page.locator('#waypoints-checkbox');
    await expect(checkbox).not.toBeChecked();

    const preview = (await previewGeometry(page))!;
    expect(elevationTicks(preview, 'm')).toEqual(['800 m', '900 m', '1000 m']);
    const pdf = await downloadPdf(page, testInfo.outputPath('trail-waypoint.pdf'));
    expectVectorProfile(pdf, preview, ['km', 'm']);
    const { content } = pdf.pageStreams[0];
    const markerGraphics = content.slice(content.indexOf('/I0 Do'), content.indexOf('/I1 Do'));
    expect(markerGraphics.match(/^[-\d. ]+ m(?:\n[-\d. ]+ c){4}\nf$/gm)).toHaveLength(3);

    await checkbox.check();
    await expect(mapWaypoint).toBeVisible();
    await expect(chartWaypoint).toHaveCount(0);
});

test('coarsens the narrow imperial print profile without changing the distance axis', async ({ page }, testInfo) => {
    await openFixture(page, 'light', true, '?narrowTrail&unit=imperial');
    await expect.poll(() => previewGeometry(page)).toBeDefined();
    const preview = (await previewGeometry(page))!;
    expect(elevationTicks(preview, 'ft')).toEqual(['2600 ft', '3000 ft', '3400 ft']);
    expect(axisTicks(preview, 'mi').map(({ text }) => text)).toEqual([
        '0 mi', '0.5 mi', '1 mi', '1.5 mi', '2 mi', '2.57 mi',
    ]);
    const distanceMarks = preview.grid.filter(({ points: [x1, y1, x2, y2] }) =>
        x1 === x2 && y2 > y1 && y2 - y1 < 10);
    expect(distanceMarks).toHaveLength(6);
    const pdf = await downloadPdf(page, testInfo.outputPath('trail-narrow-imperial.pdf'));
    expectVectorProfile(pdf, preview, ['mi', 'ft']);
});

test('exports the resized landscape chart in imperial units after replacing its route', async ({ page }, testInfo) => {
    await openFixture(page, 'dark', true, '?unit=imperial');
    const profile = () => page.evaluate(() => (window as FixtureWindow).elevationFixture?.profile());
    await expect.poll(profile).toBeDefined();
    const initial = (await profile())!;
    expectAxisFont((await previewGeometry(page))!, ['mi', 'ft'], 10);
    const belowSeaLevel = trail.expand.gpx_data
        .replace(/<ele>(\d+)<\/ele>/g, (_, n) => `<ele>${Number(n) - 800}</ele>`)
        .replace('<ele>-360</ele>', '<ele>-450</ele>');
    // Make both changes and click before the preview's resize observer runs.
    const pdf = await downloadPdf(page, testInfo.outputPath('trail-landscape.pdf'), () =>
        page.getByRole('button', { name: 'Print!', exact: true }).evaluate((button: HTMLButtonElement, gpx) => {
            (window as FixtureWindow).elevationFixture!.setTrack(gpx);
            const orientation = document.querySelector<HTMLOptionElement>('option[value="landscape"]')!.parentElement as HTMLSelectElement;
            orientation.value = 'landscape';
            orientation.dispatchEvent(new Event('change', { bubbles: true }));
            button.click();
        }, belowSeaLevel));
    await expect.poll(async () => (await profile())?.plotWidth).toBeGreaterThan(initial.plotWidth);
    await expect.poll(async () => (await profile())?.stroke.stops).not.toEqual(initial.stroke.stops);
    const preview = (await previewGeometry(page))!;
    expect(preview.base).toBeCloseTo(preview.plotTop, 7); // All negative: fill extends upward to the origin.
    expect(elevationTicks(preview, 'ft')).toEqual(['-2000 ft', '-1000 ft']);
    expectVectorProfile(pdf, preview, ['mi', 'ft'], 12);
    const layout = expectPageLayout(pdf);
    expect(layout.separatorY - layout.mapHeight).toBeCloseTo(39, 8);

    // Going back must not leave the larger landscape font on either axis.
    await page.locator('select').filter({ has: page.locator('option[value="landscape"]') }).selectOption('portrait');
    const portraitPdf = await downloadPdf(page, testInfo.outputPath('trail-return-to-portrait.pdf'));
    const portrait = (await previewGeometry(page))!;
    expect(portrait.width).toBeLessThan(preview.width);
    expectVectorProfile(portraitPdf, portrait, ['mi', 'ft']);
});

for (const [paper, width, height] of [['a4', 210, 297], ['letter', 215.9, 279.4]] as const) {
    for (const orientation of ['portrait', 'landscape'] as const) {
        test(`fits the long trail and elevation profile on ${paper.toUpperCase()} ${orientation}`, async ({ page }, testInfo) => {
            const imperial = paper === 'letter' && orientation === 'landscape';
            await openFixture(page, 'light', true, `?longTrail${imperial ? '&unit=imperial' : ''}`);
            await page.locator('select').filter({ has: page.locator('option[value="letter"]') }).selectOption(paper);
            await page.locator('select').filter({ has: page.locator('option[value="landscape"]') }).selectOption(orientation);
            await expect.poll(() => previewGeometry(page)).toBeDefined();
            const pdf = await downloadPdf(page, testInfo.outputPath(`long-trail-${paper}-${orientation}.pdf`));
            const preview = (await previewGeometry(page))!;
            const tickFontSize = orientation === 'landscape' ? 12 : 10;
            const exported = expectVectorProfile(pdf, preview, imperial ? ['mi', 'ft'] : ['km', 'm'], tickFontSize);
            expect(exported.widthMm).toBeCloseTo(orientation === 'landscape' ? height : width, 8);
            expect(exported.heightMm).toBeCloseTo(orientation === 'landscape' ? width : height, 8);
            if (paper === 'a4' && orientation === 'portrait') {
                expect(exported.profileWidth).toBeLessThan(profileWidthMm);
            } else {
                expect(exported.profileWidth).toBeCloseTo(profileWidthMm, 8);
            }
            const chart = (await page.locator('#paper #elevation-profile-chart').boundingBox())!;
            const footer = (await page.locator('#paper h4').locator('..').boundingBox())!;
            expect(chart.y + chart.height).toBeLessThanOrEqual(footer.y + 0.01);
            await expect(page.locator('#ruler text').nth(1)).toHaveCSS('font-size', '12px');
        });
    }
}

test('keeps a wide trail location above the fixed logo', async ({ page }, testInfo) => {
    await openFixture(page, 'light', true, '?wideLocation');
    await expect.poll(() => previewGeometry(page)).toBeDefined();
    const pdf = await downloadPdf(page, testInfo.outputPath('trail-wide-location.pdf'));
    const layout = expectProfilePlacement(pdf, (await previewGeometry(page))!);
    expect(layout.location.right).toBeGreaterThan(layout.logoLeft);
    expect(layout.width).toBeLessThan(profileWidthMm);
});

test('preserves a short profile and the axes-only preview when the elevations are missing', async ({ page }, testInfo) => {
    await openFixture(page, 'light', true);
    await expect.poll(() => previewGeometry(page)).toBeDefined();
    const gpx = (first: string, second: string) => `<gpx version="1.1"><trk><trkseg><trkpt lat="47" lon="8">${first}</trkpt><trkpt lat="47.0001" lon="8.0001">${second}</trkpt></trkseg></trk></gpx>`;
    const setTrack = (gpx: string) => page.evaluate(gpx => (window as FixtureWindow).elevationFixture!.setTrack(gpx), gpx);
    await setTrack(gpx('<ele>7</ele>', '<ele>10</ele>'));
    await expect.poll(async () => (await previewGeometry(page))?.curve.length).toBe(2);
    const preview = (await previewGeometry(page))!;
    expect(preview.stroke.stops).toHaveLength(1);
    expect(elevationTicks(preview, 'm')).toEqual(['8 m', '9 m']);
    const pdf = await downloadPdf(page, testInfo.outputPath('trail-short.pdf'));
    expectVectorProfile(pdf, preview, ['km', 'm']);

    await setTrack(gpx('', ''));
    await expect.poll(async () => (await previewGeometry(page))?.curve.length).toBe(0);
    const flat = (await previewGeometry(page))!;
    const flatPdf = await downloadPdf(page, testInfo.outputPath('trail-flat.pdf'));
    expectExistingImages(flatPdf);
    const { content } = flatPdf.pageStreams[0];
    expect(content).not.toContain('/ElevationStroke');
    expect(content).not.toContain('/ElevationShading');
    expect(flat.labels.length).toBeGreaterThan(0);
    expect(elevationTicks(flat, 'm')).toHaveLength(0);
    expectProfilePlacement(flatPdf, flat);
    for (const { fontSize } of flat.labels) expect(fontSize).toBe(10);
    expect([...content.matchAll(/ Tm\n\(([^)]+)\) Tj/g)].map(([, text]) => text))
        .toEqual(flat.labels.map(label => label.text));
});

test('keeps exporting a map when no elevation preview is available', async ({ page }, testInfo) => {
    await openFixture(page, 'light', true, '?noTrack');
    const pdf = await downloadPdf(page, testInfo.outputPath('trail-no-track.pdf'));
    expectExistingImages(pdf);
    expect(pdf.pageStreams[0].content).not.toContain('/Elevation');
    const layout = expectPageLayout(pdf);
    expect(layout.separatorY - layout.mapHeight).toBeCloseTo(39, 8);
});

test('compresses both pages and reuses the existing footer image when adding the description', async ({ page }, testInfo) => {
    await openFixture(page, 'light', true);
    await expect.poll(() => previewGeometry(page)).toBeDefined();
    await page.locator('#description-checkbox').check();
    const pdf = await downloadPdf(page, testInfo.outputPath('trail-description.pdf'));
    expectExistingImages(pdf);
    expect(pdf.pageStreams).toHaveLength(2);
    const [map, description] = pdf.pageStreams;
    expect(description.content).toMatch(/BT\n[\s\S]*? Tj\nET/);
    expect(description.content.match(/^\/I\d+ Do$/gm)).toEqual(['/I2 Do']);
    expect(pdf.reference(description.page, 'Resources')).toBe(pdf.reference(map.page, 'Resources'));
});

for (const count of [50_000, 150_000]) {
    test(`compresses the A4 vector profile without dropping any of ${count} GPX points`, async ({ page }, testInfo) => {
        test.setTimeout(60_000);
        await openFixture(page, 'light', true);
        await replaceTrack(page, denseTrack(count), count);
        const preview = (await previewGeometry(page))!;
        expect(preview.curve.length).toBe(count);
        expect(preview.curve[0].op).toBe('m');
        expect(preview.curve.every(({ op }, i) => i === 0 || op === 'c')).toBe(true);

        const pdf = await downloadPdf(page, testInfo.outputPath('trail-dense.pdf'));
        const { widthMm, heightMm } = expectVectorProfile(pdf, preview, ['km', 'm']);
        expect(widthMm).toBeCloseTo(210, 8);
        expect(heightMm).toBeCloseTo(297, 8);
        const { storedBytes, content } = pdf.pageStreams[0];
        // Compare the actual compressed payload to the same decoded stream.
        // This is a ratio for these fixtures, not a limit on export size.
        expect(storedBytes / Buffer.byteLength(content, 'latin1')).toBeLessThan(0.5);
    });
}

test('preserves a sharp source miter across coincident track points', async ({ page }, testInfo) => {
    await openFixture(page, 'light', true);
    const points = [
        [8, 380], [8.04, 400], [8.081, 420], [8.09, 585], [8.09, 585], [8.09, 585],
        [8.099, 420], [8.14, 400], [8.18, 380],
    ];
    const track = points.map(([lon, ele]) => `<trkpt lat="47" lon="${lon}"><ele>${ele}</ele></trkpt>`).join('');
    await replaceTrack(page, `<gpx version="1.1"><trk><trkseg>${track}</trkseg></trk></gpx>`, points.length);
    const preview = (await previewGeometry(page))!;
    const [incoming, repeatedA, repeatedB, outgoing] = preview.curve.slice(3, 7);
    const vertex = incoming.coords.slice(-2);
    for (const command of [repeatedA, repeatedB]) {
        expect(command).toEqual({ op: 'c', coords: [...vertex, ...vertex, ...vertex] });
    }
    const [ax, ay] = vertex.map((p, i) => p - incoming.coords[i + 2]);
    const [bx, by] = vertex.map((p, i) => outgoing.coords[i] - p);
    // Check the end tangents on either side of the stationary cubics, not
    // angles between sampled points on a smooth curve.
    const cosine = (ax * bx + ay * by) / (Math.hypot(ax, ay) * Math.hypot(bx, by));
    const miterRatio = Math.sqrt(2 / (1 + cosine));
    expect(miterRatio).toBeGreaterThan(1.5);
    expect(miterRatio).toBeLessThan(10);

    const pdf = await downloadPdf(page, testInfo.outputPath('trail-miter.pdf'));
    expectVectorProfile(pdf, preview, ['km', 'm']);
});
