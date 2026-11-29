import { createServer as createHttpServer, type Server } from 'node:http';
import { fileURLToPath } from 'node:url';
import { expect, type Page } from '@playwright/test';
import type { Map as MapLibreMap, StyleSpecification } from 'maplibre-gl';
import { createServer as createViteServer, type ViteDevServer } from 'vite';

export const trailName = 'North-South Print Test';
const trailId = 'northsouthtrail';
const metadataOnlyId = 'nogpxtrail';
const points = Array.from({ length: 181 }, (_, i): [number, number] => [
    9.7 + 0.012 * Math.sin(i / 17),
    46.5 + 0.0075 * i,
]);
const gpx = `<gpx version="1.1" creator="print-fit-fixture" xmlns="http://www.topografix.com/GPX/1/1">
    <trk><name>${trailName}</name><trkseg>${points.map(([lon, lat], i) =>
        `<trkpt lat="${lat}" lon="${lon}"><ele>${Math.round(620 + 75 * Math.sin(i / 15))}</ele></trkpt>`,
    ).join('')}</trkseg></trk>
</gpx>`;
const trail = {
    id: trailId, name: trailName, author: 'testauthor', date: '2026-06-14', photos: [],
    collectionId: 'trails', collectionName: 'trails', public: true,
    distance: 150200, duration: 120000, elevation_gain: 340, elevation_loss: 325,
    location: 'Alpine fixture', gpx: 'north-south.gpx', bounding_box_diagonal: 150200,
    expand: { waypoints_via_trail: [], summit_logs_via_trail: [] },
};

async function listen(server: Server) {
    await new Promise<void>((resolve, reject) => {
        server.once('error', reject);
        server.listen(0, '127.0.0.1', () => {
            server.off('error', reject);
            resolve();
        });
    });
    const address = server.address();
    if (!address || typeof address === 'string') throw new Error('Missing print fixture server address');
    return `http://127.0.0.1:${address.port}`;
}

export async function startPrintTrailFixture() {
    let vite: ViteDevServer | undefined;
    const web = createHttpServer((req, res) => {
        if (vite) vite.middlewares(req, res);
        else res.writeHead(503).end();
    });
    const backend = createHttpServer((req, res) => {
        if (req.method === 'GET') {
            const json = (body: unknown) => res.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify(body));
            const path = req.url?.split('?')[0];
            if (path === '/search/token') return json({ token: 'fixture-token' });
            if (path === `/remote/trail/${trailId}`) return json(trail);
            if (path === `/remote/trail/${metadataOnlyId}`) return json({ ...trail, id: metadataOnlyId, gpx: '' });
            if (path === `/api/files/trails/${trailId}/${trail.gpx}`) {
                return res.writeHead(200, { 'content-type': 'application/gpx+xml' }).end(gpx);
            }
        }
        res.writeHead(404).end(`Unexpected print fixture request: ${req.method} ${req.url}`);
    });
    const previousEnv = new Map<string, string | undefined>();
    function setEnv(key: string, value: string) {
        previousEnv.set(key, process.env[key]);
        process.env[key] = value;
    }
    async function close() {
        try {
            await vite?.close();
        } finally {
            await Promise.all([web, backend].map(server => new Promise<void>(resolve => {
                server.close(() => resolve());
                server.closeAllConnections();
            })));
            for (const [key, value] of previousEnv) {
                if (value === undefined) delete process.env[key];
                else process.env[key] = value;
            }
        }
    }

    try {
        const origin = await listen(web);
        const backendUrl = await listen(backend);
        setEnv('ORIGIN', origin);
        setEnv('PUBLIC_POCKETBASE_URL', backendUrl);
        setEnv('MEILI_URL', backendUrl);
        setEnv('PUBLIC_PRIVATE_INSTANCE', 'false');
        setEnv('PUBLIC_DISABLE_SIGNUP', 'false');
        vite = await createViteServer({
            root: fileURLToPath(new URL('../../../', import.meta.url)),
            logLevel: 'error',
            server: { middlewareMode: true, hmr: false, ws: false },
            plugins: [{
                name: 'print-trail-observer',
                enforce: 'pre',
                transform(code, id, options) {
                    if (options?.ssr || !id.endsWith('/trail/map_with_elevation_maplibre.svelte')) return;
                    const createMap = 'map = new M.Map(finalMapOptions);';
                    if (!code.includes(createMap)) throw new Error('Cannot observe the print map instance');
                    // Expose the real map without wrapping camera or rendering methods.
                    return code.replace(createMap, `${createMap}\nObject.assign(window, { printTrailMap: map });`);
                },
            }],
        });
        return { origin, close };
    } catch (error) {
        await close();
        throw error;
    }
}

type Frame = {
    camera: { center: [number, number]; zoom: number; pitch: number; bearing: number };
    size: { width: number; height: number };
    bitmap: { width: number; height: number };
    projected: Array<{ x: number; y: number }>;
    margin: number;
};

declare global {
    interface Window {
        printTrailMap?: MapLibreMap;
        printFixture: { snapshot: () => Frame; captures: Frame[]; trustedClicks: number };
    }
}

export async function openPrintTrail(page: Page, origin: string, hasGpx = true) {
    const style: StyleSpecification = {
        version: 8,
        glyphs: `${origin}/fixture-glyphs/{fontstack}/{range}.pbf`,
        sources: {},
        layers: [{ id: 'fixture-background', type: 'background', paint: { 'background-color': '#eeeede' } }],
    };
    await page.route('**/*', route => {
        const url = new URL(route.request().url());
        if (url.origin !== origin) return route.abort('blockedbyclient');
        if (url.pathname === '/styles/ofm.json') return route.fulfill({ json: style });
        if (url.pathname.startsWith('/fixture-glyphs/')) {
            return route.fulfill({ contentType: 'application/x-protobuf', body: Buffer.alloc(0) });
        }
        return route.continue();
    });
    await page.addInitScript((points) => {
        const snapshot = (): Frame => {
            const map = window.printTrailMap!;
            const { clientWidth: width, clientHeight: height, width: bitmapWidth, height: bitmapHeight } = map.getCanvas();
            const projected = points.map(point => {
                const { x, y } = map.project(point);
                return { x, y };
            });
            return {
                camera: { center: map.getCenter().toArray(), zoom: map.getZoom(), pitch: map.getPitch(), bearing: map.getBearing() },
                size: { width, height },
                bitmap: { width: bitmapWidth, height: bitmapHeight },
                projected,
                margin: Math.min(...projected.flatMap(({ x, y }) => [x, width - x, y, height - y])),
            };
        };
        window.printFixture = { snapshot, captures: [], trustedClicks: 0 };
        const toDataURL = HTMLCanvasElement.prototype.toDataURL;
        HTMLCanvasElement.prototype.toDataURL = function (...args) {
            if (this === window.printTrailMap?.getCanvas()) window.printFixture.captures.push(snapshot());
            return toDataURL.apply(this, args);
        };
    }, points);

    expect((await page.goto(`${origin}/map/trail/local/${hasGpx ? trailId : metadataOnlyId}/print`))?.status()).toBe(200);
    await page.waitForFunction(id => {
        const map = window.printTrailMap;
        return map?.loaded() && !map.isMoving() && (!id || (
            map.getLayer(id) && map.isSourceLoaded(id) && document.querySelector('#ruler rect') &&
            document.querySelector<HTMLImageElement>('#qrcode')?.naturalWidth &&
            document.querySelector<HTMLCanvasElement>('#elevation-profile-chart')?.width
        ));
    }, hasGpx ? trailId : null, { timeout: 20_000 });
    if (hasGpx) {
        // The PDF embeds this static asset synchronously; warm its same-origin image cache.
        await page.evaluate(async () => {
            const logo = new Image();
            logo.src = '/imgs/logo_text_dark.png';
            await logo.decode();
        });
    }
}
