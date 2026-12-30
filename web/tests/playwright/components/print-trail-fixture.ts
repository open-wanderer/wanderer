import { createServer as createHttpServer, type Server } from 'node:http';
import { fileURLToPath } from 'node:url';
import { crc32, deflateSync } from 'node:zlib';
import { expect, type Page } from '@playwright/test';
import type { StyleSpecification } from 'maplibre-gl';
import { createServer as createViteServer, type ViteDevServer } from 'vite';

export const trailName = 'North-South Print Test';
export const detailTilePath = '/fixture-tiles/detail/8/134/89.png';
export const ink = {
    north: 0xe64a19, south: 0x25813a,
    start: 0xd80070, middle: 0x009ba8, end: 0x8e4700,
    detail: 0xf6d261,
};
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
        const path = req.url?.split('?')[0];
        if (path?.startsWith('/fixture-tiles/')) {
            res.writeHead(200, { 'content-type': 'image/png' }).end(path === detailTilePath ? detailTile : baseTile);
        } else if (vite) vite.middlewares(req, res);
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
            // Keep Vite's dev-client socket on this fixture's loopback port.
            server: { middlewareMode: true, hmr: false, ws: { server: web } },
        });
        return { origin, close };
    } catch (error) {
        await close();
        throw error;
    }
}

const tileSize = 256;

function tilePng(pixel: (x: number, y: number) => number) {
    const chunk = (type: string, bytes: Buffer) => {
        const result = Buffer.alloc(12 + bytes.length);
        result.writeUInt32BE(bytes.length);
        result.write(type, 4);
        bytes.copy(result, 8);
        result.writeUInt32BE(crc32(result.subarray(4, -4)), result.length - 4);
        return result;
    };
    const header = Buffer.alloc(13);
    header.writeUInt32BE(tileSize, 0);
    header.writeUInt32BE(tileSize, 4);
    header.set([8, 2], 8); // 8-bit RGB
    const stride = 1 + tileSize * 3;
    const rows = Buffer.alloc(stride * tileSize);
    for (let y = 0; y < tileSize; y++) {
        for (let x = 0; x < tileSize; x++) rows.writeUIntBE(pixel(x, y), y * stride + 1 + x * 3, 3);
    }
    return Buffer.concat([
        Buffer.from('89504e470d0a1a0a', 'hex'), chunk('IHDR', header),
        chunk('IDAT', deflateSync(rows)), chunk('IEND', Buffer.alloc(0)),
    ]);
}

const baseTile = tilePng((x, y) => (x < 3 || y < 3 ? 0xdad3c2 : 0xeeeede));
const detailTile = tilePng(() => ink.detail);
const hex = (color: number) => '#' + color.toString(16).padStart(6, '0');

function fixtureStyle(origin: string, hasGpx: boolean): StyleSpecification {
    // Equal-width rectangles at different latitudes give a visible perspective
    // cue. The two fixtures have different geographic extents, not different maps.
    const [west, east, north, south, depth] = hasGpx
        ? [9.84, 10.04, 47.42, 46.93, 0.09]
        : [-1, 31, 32, -24, 8];
    return {
        version: 8,
        glyphs: `${origin}/fixture-glyphs/{fontstack}/{range}.pbf`,
        sources: {
            base: { type: 'raster', tiles: [`${origin}/fixture-tiles/base/{z}/{x}/{y}.png`], tileSize },
            detail: {
                type: 'raster', tiles: [`${origin}/fixture-tiles/detail/{z}/{x}/{y}.png`], tileSize,
                minzoom: 8, maxzoom: 8, bounds: [9.68, 47.15, 9.72, 47.20],
            },
            references: {
                type: 'geojson',
                data: {
                    type: 'FeatureCollection',
                    features: [
                        ...[[north, ink.north], [south, ink.south]].map(([lat, color]) => ({
                            type: 'Feature' as const,
                            properties: { color: hex(color) },
                            geometry: {
                                type: 'Polygon' as const,
                                coordinates: [[[west, lat], [east, lat], [east, lat - depth], [west, lat - depth], [west, lat]]],
                            },
                        })),
                        ...(hasGpx ? [
                            [points[0], ink.start], [points[90], ink.middle], [points.at(-1)!, ink.end],
                        ] as const : []).map(([coordinates, color]) => ({
                            type: 'Feature' as const,
                            properties: { color: hex(color) },
                            geometry: { type: 'Point' as const, coordinates },
                        })),
                    ],
                },
            },
        },
        layers: [
            { id: 'fixture-background', type: 'background', paint: { 'background-color': '#eeeede' } },
            { id: 'fixture-base', type: 'raster', source: 'base', paint: { 'raster-fade-duration': 0 } },
            // Zooming out from the fitted trail brings this one real tile into
            // view. The test can delay just its response without changing the map.
            { id: 'fixture-detail', type: 'raster', source: 'detail', maxzoom: 8, paint: { 'raster-fade-duration': 0 } },
            { id: 'fixture-landmarks', type: 'fill', source: 'references', paint: { 'fill-color': ['get', 'color'] } },
            {
                id: 'fixture-trail-references', type: 'circle', source: 'references',
                paint: { 'circle-color': ['get', 'color'], 'circle-radius': 9 },
            },
        ],
    };
}

export async function openPrintTrail(page: Page, origin: string, hasGpx = true) {
    const style = fixtureStyle(origin, hasGpx);
    await page.route('**/*', route => {
        const url = new URL(route.request().url());
        if (url.origin !== origin) return route.abort('blockedbyclient');
        if (url.pathname === '/styles/ofm.json') return route.fulfill({ json: style });
        if (url.pathname.startsWith('/fixture-glyphs/')) {
            return route.fulfill({ contentType: 'application/x-protobuf', body: Buffer.alloc(0) });
        }
        return route.continue();
    });

    expect((await page.goto(`${origin}/map/trail/local/${hasGpx ? trailId : metadataOnlyId}/print`))?.status()).toBe(200);
    await expect(page.locator('.maplibregl-canvas')).toBeVisible({ timeout: 20_000 });
    if (hasGpx) {
        await expect(page.locator('#ruler rect').first()).toBeAttached();
        await expect(page.locator('#elevation-profile-chart')).toBeVisible();
        await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.naturalWidth)).toBeGreaterThan(0);
        // The PDF embeds this static asset synchronously; warm its same-origin image cache.
        await page.evaluate(async () => {
            const logo = new Image();
            logo.src = '/imgs/logo_text_dark.png';
            await logo.decode();
        });
    }
}
