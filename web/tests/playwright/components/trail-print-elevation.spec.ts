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
                    const addColorStop = CanvasGradient.prototype.addColorStop;
                    CanvasGradient.prototype.addColorStop = function (offset, color) {
                        addColorStop.call(this, offset, color);
                        if (!gradients.has(this)) gradients.set(this, { id: ++gradientId, stops: [] });
                        gradients.get(this).stops.push({ offset, color });
                    };

                    const target = document.getElementById('fixture');
                    if (location.pathname.endsWith('/print')) mount(Print, { target });
                    else mount(Map, { target, props: { trails: [get(trail)] } });
                    window.elevationFixture = {
                        async toggleTheme() { toggleTheme(); await tick(); },
                        palette() {
                            const chart = Chart.getChart('elevation-profile-chart');
                            const dataset = chart?.data.datasets[0];
                            if (!dataset?.data.length) return;
                            const { x, y } = chart.options.scales;
                            return [dataset.backgroundColor, x.ticks.color, y.ticks.color, y.grid.color];
                        },
                        stroke() {
                            const chart = Chart.getChart('elevation-profile-chart');
                            const line = chart?.getDatasetMeta(0).dataset;
                            const gradient = gradients.get(line?.options?.borderColor);
                            if (!gradient || chart.data.labels.length < 5) return;
                            const { labels, datasets: [{ data }] } = chart.data;
                            return {
                                ...gradient,
                                grade: 100 * (data[4] - data[3]) / (1000 * (labels[4] - labels[3])),
                                steepOffset: labels[3] / labels.at(-1),
                                plotWidth: chart.chartArea.width,
                                borderWidth: line.options.borderWidth,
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
const palettes = {
    paper: ['#66ccff22', '#000c', '#000c', '#0002'],
    light: ['#242734', '#0009', '#0009', '#0002'],
    dark: ['#191b24', '#ddd8', '#ddd8', '#ddd2'],
};
type RenderedStroke = {
    id: number;
    stops: { offset: number; color: string }[];
    grade: number;
    steepOffset: number;
    plotWidth: number;
    borderWidth: number;
};
type FixtureWindow = Window & {
    elevationFixture?: {
        toggleTheme: () => Promise<void>;
        palette: () => string[] | undefined;
        stroke: () => RenderedStroke | undefined;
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

for (const initialTheme of ['light', 'dark'] as const) {
    const newTheme = initialTheme === 'light' ? 'dark' : 'light';
    for (const print of [true, false]) {
        test(`${print ? 'print' : 'screen'} elevation colors and steep stroke from ${initialTheme} to ${newTheme}`, async ({ page }, testInfo) => {
            await openFixture(page, initialTheme, print);
            const chart = page.locator(print ? '#paper #elevation-profile-chart' : '#map #elevation-profile-chart');
            const palette = () => page.evaluate(() => (window as FixtureWindow).elevationFixture?.palette());
            const stroke = () => page.evaluate(() => (window as FixtureWindow).elevationFixture?.stroke());
            const expectSteepStroke = async () => {
                const rendered = (await stroke())!;
                expect(rendered).toBeDefined();
                expect(rendered.grade).toBeGreaterThanOrEqual(25);
                expect(rendered.borderWidth).toBeGreaterThan(0);
                const steepStop = rendered.stops.find(stop => Math.abs(stop.offset - rendered.steepOffset) < 1e-6);
                expect(steepStop?.color).toBe(print ? '#838812' : '#f0f921');
                return rendered;
            };
            await expect(chart).toBeVisible();
            await expect.poll(palette).toEqual(palettes[print ? 'paper' : initialTheme]);
            await expectSteepStroke();

            if (print) {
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
            await expect.poll(palette).toEqual(palettes[print ? 'paper' : newTheme]);
            const beforeResize = await expectSteepStroke();
            if (print) {
                await page.locator('#paper').evaluate(paper => { paper.style.width = '24cm'; });
                await expect.poll(async () => (await stroke())?.plotWidth).toBeGreaterThan(beforeResize.plotWidth);
                const resized = await expectSteepStroke();
                expect(resized.id).not.toBe(beforeResize.id);
                expect(resized.stops).toEqual(beforeResize.stops);
            }
        });
    }
}
