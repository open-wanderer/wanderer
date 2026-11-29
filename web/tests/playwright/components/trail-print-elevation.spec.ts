import { expect, test, type Page } from '@playwright/test';
import { svelte, vitePreprocess } from '@sveltejs/vite-plugin-svelte';
import tailwindcss from '@tailwindcss/vite';
import { writeFile } from 'node:fs/promises';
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
                if (id === '\0$app/state') return 'export const page = { url: new URL(location.href), data: { settings: { unit: "metric" } } };';
                if (id === '\0$app/env') return 'export const browser = true;';
                if (id === '\0fixture:trail') return `
                    import { writable } from 'svelte/store';
                    export const trail = writable(${JSON.stringify(trail)});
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

                    const target = document.getElementById('fixture');
                    if (location.pathname.endsWith('/print')) mount(Print, { target });
                    else mount(Map, { target, props: { trails: [get(trail)] } });
                    window.elevationFixture = {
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
type FixtureWindow = Window & {
    elevationFixture?: {
        toggleTheme: () => Promise<void>;
        setTrack: (gpx: string) => void;
        profile: () => RenderedProfile | undefined;
        fillPixels: () => { stroke: number[]; interior: number[][] }[];
    };
};

let assets: Awaited<ReturnType<typeof buildFixture>>;
test.beforeAll(async () => { assets = await buildFixture(); });

async function openFixture(page: Page, theme: Theme, print: boolean) {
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
    await page.goto(`${origin}/map/trail/fixture/${trail.id}${print ? '/print' : ''}`);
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
