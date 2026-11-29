import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { inflateSync } from 'node:zlib';
import { expect, type Download, type Page } from '@playwright/test';
import { ink, trailName } from './print-trail-fixture';

export type Raster = { width: number; height: number; rgb: Buffer };
type ObservedCanvas = HTMLCanvasElement & { fixtureMapPngs?: string[] };
export const mapCanvas = (page: Page) => page.locator('#paper .maplibregl-canvas');
export const fingerprint = ({ rgb }: Raster) => createHash('sha256').update(rgb).digest('hex');

export async function observeMapEncodings(page: Page) {
    const canvas = mapCanvas(page);
    await canvas.evaluate((element: ObservedCanvas) => {
        const encode = element.toDataURL;
        const dimensions: string[] = [];
        const pngs: string[] = element.fixtureMapPngs = [];
        // Observe only this DOM canvas; retain both native PNGs without changing them.
        element.toDataURL = function (this: ObservedCanvas, ...args) {
            const png = encode.apply(this, args);
            pngs.push(png);
            dimensions.push(`${this.width}x${this.height}`);
            this.dataset.fixtureMapEncodes = dimensions.join(',');
            return png;
        };
    });
    return canvas;
}

export async function readMapRaster(page: Page, encodeIndex?: number): Promise<Raster> {
    const { width, height, data } = await mapCanvas(page).evaluate(async (canvas: ObservedCanvas, index) => {
        let source: HTMLCanvasElement | HTMLImageElement = canvas;
        if (index !== undefined) {
            const png = canvas.fixtureMapPngs?.[index];
            if (!png) throw new Error(`Missing native map encode at index ${index}`);
            const image = new Image();
            image.src = png;
            await image.decode();
            source = image;
        }
        const { width, height } = source;
        const copy = document.createElement('canvas');
        Object.assign(copy, { width, height });
        const context = copy.getContext('2d', { willReadFrequently: true })!;
        context.drawImage(source, 0, 0);
        const rgba = context.getImageData(0, 0, width, height).data;
        // The fixture style is opaque. Keep the same RGB layout as the PDF,
        // and compress the buffer only for transport out of the browser.
        const rgb = new Uint8Array(width * height * 3);
        for (let i = 0, j = 0; i < rgba.length; i += 4, j += 3) {
            rgb[j] = rgba[i];
            rgb[j + 1] = rgba[i + 1];
            rgb[j + 2] = rgba[i + 2];
        }
        const stream = new Blob([rgb]).stream().pipeThrough(new CompressionStream('deflate'));
        const bytes = new Uint8Array(await new Response(stream).arrayBuffer());
        let binary = '';
        for (let i = 0; i < bytes.length; i += 8192) binary += String.fromCharCode(...bytes.subarray(i, i + 8192));
        return { width, height, data: btoa(binary) };
    }, encodeIndex);
    return { width, height, rgb: inflateSync(Buffer.from(data, 'base64')) };
}

function matchesInk(rgb: Buffer, i: number, color: number | 'trail') {
    const r = rgb[i], g = rgb[i + 1], b = rgb[i + 2];
    return color === 'trail' ? b > Math.max(r, g) + 60 : ((r << 16) | (g << 8) | b) === color;
}

export function findInk({ width, height, rgb }: Raster, color: number | 'trail') {
    let left = width, top = height, right = -1, bottom = -1, gap = 0;
    for (let y = 0, i = 0; y < height; y++) {
        let rowPainted = false;
        for (let x = 0; x < width; x++, i += 3) {
            if (!matchesInk(rgb, i, color)) continue;
            left = Math.min(left, x);
            right = Math.max(right, x);
            rowPainted = true;
        }
        if (!rowPainted) continue;
        top = Math.min(top, y);
        if (bottom >= 0) gap = Math.max(gap, y - bottom - 1);
        bottom = y;
    }
    if (bottom < 0) return;
    return { left, top, right, bottom, gap, x: (left + right) / 2, y: (top + bottom) / 2 };
}

export function cameraCues(raster: Raster) {
    const north = findInk(raster, ink.north);
    const south = findInk(raster, ink.south);
    if (!north || !south) return;
    const dx = north.x - south.x, dy = south.y - north.y;
    const northWidth = north.right - north.left + 1, southWidth = south.right - south.left + 1;
    return {
        // The farther rectangle narrows under pitch. Bearing tilts the
        // north-to-south axis; zoom and pan change its span and position.
        perspective: northWidth / southWidth,
        widthDifference: Math.abs(northWidth - southWidth),
        angle: Math.atan2(dx, dy) * 180 / Math.PI,
        span: Math.hypot(dx, dy),
        x: (north.x + south.x) / 2 - raster.width / 2,
        y: (north.y + south.y) / 2 - raster.height / 2,
    };
}

export function expectFullTrack(raster: Raster, pixelsPerCssPixel = 1) {
    const stroke = findInk(raster, 'trail');
    if (!stroke) throw new Error('Missing blue trail in rendered map');
    const expectInset = ({ left, top, right, bottom }: NonNullable<ReturnType<typeof findInk>>, name: string) => {
        expect(Math.min(left, top, raster.width - 1 - right, raster.height - 1 - bottom),
            `${name} must not touch the map edge`).toBeGreaterThan(0);
    };
    const references = (['start', 'middle', 'end'] as const).map(name => {
        const reference = findInk(raster, ink[name]);
        if (!reference) throw new Error(`Missing trail ${name} reference in rendered map`);
        expectInset(reference, `GPX ${name} reference`);
        return reference;
    });
    expectInset(stroke, 'blue trail stroke');
    const [start, , end] = references;
    expect(Math.abs(stroke.bottom - start.y), 'blue stroke ends at the GPX start').toBeLessThanOrEqual(6 * pixelsPerCssPixel);
    expect(Math.abs(stroke.top - end.y), 'blue stroke ends at the GPX finish').toBeLessThanOrEqual(6 * pixelsPerCssPixel);
    // Small white direction carets interrupt the blue ink, but a missing
    // section of the route would leave a much larger gap.
    expect(stroke.gap, 'no gap larger than a direction caret in the trail').toBeLessThanOrEqual(10 * pixelsPerCssPixel);
    const radius = Math.ceil(5 * pixelsPerCssPixel);
    const offsets = Array.from({ length: 2 * radius + 1 }, (_, i) => i - radius);
    for (const { x, y } of references) {
        const nearStroke = offsets.some(dy =>
            offsets.some(dx => {
                const px = Math.round(x) + dx, py = Math.round(y) + dy;
                return px >= 0 && px < raster.width && py >= 0 && py < raster.height &&
                    matchesInk(raster.rgb, 3 * (py * raster.width + px), 'trail');
            }),
        );
        expect(nearStroke, `blue trail through reference (${x}, ${y})`).toBe(true);
    }
    return { stroke, references };
}

function decodeFastRgb(stream: Buffer, width: number, height: number) {
    // jsPDF's FAST PNG path prefixes each Flate-inflated row with a Sub
    // filter byte. Undo RGB deltas against the previous pixel within that row.
    const filtered = inflateSync(stream);
    const stride = width * 3;
    expect(filtered.length).toBe((stride + 1) * height);
    const rgb = Buffer.alloc(stride * height);
    for (let row = 0; row < height; row++) {
        const start = row * (stride + 1), dest = row * stride;
        if (filtered[start] !== 1) throw new Error(`Expected PNG Sub filter on map row ${row}`);
        for (let i = 0; i < stride; i++) {
            rgb[dest + i] = filtered[start + 1 + i] + (i < 3 ? 0 : rgb[dest + i - 3]);
        }
    }
    return rgb;
}

export async function readPdfMap(download: Download, paperMm: readonly [number, number], encoding: 'raw' | 'fast') {
    expect(download.suggestedFilename()).toBe(`${trailName}.pdf`);
    const bytes = await readFile(await download.path());
    const pdf = bytes.toString('latin1');
    expect(pdf.startsWith('%PDF-')).toBe(true);
    const mediaBox = pdf.match(/^\/MediaBox \[0 0 ([\d.]+) ([\d.]+)\]$/m);
    const placement = pdf.match(/^([\d.]+) 0 0 ([\d.]+) ([-\d.]+) ([-\d.]+) cm\n\/I0 Do$/m);
    if (!mediaBox || !placement) throw new Error('Missing page dimensions or painted map in downloaded PDF');
    const ptToMm = (pt: string) => Number(pt) * 25.4 / 72;
    const [paperWidth, paperHeight] = mediaBox.slice(1).map(ptToMm);
    expect(paperWidth).toBeCloseTo(paperMm[0], 2);
    expect(paperHeight).toBeCloseTo(paperMm[1], 2);
    const [mapWidth, mapHeight, left, bottom] = placement.slice(1).map(ptToMm);
    const margins = { left, bottom, top: paperHeight - mapHeight - bottom, right: paperWidth - mapWidth - left };
    expect(Math.min(...Object.values(margins)), 'map inset from all paper edges (mm)').toBeGreaterThan(0);

    // Follow the painted XObject and read its actual jsPDF RGB stream, not
    // the browser's capture metadata or an unpainted image resource.
    const imageId = pdf.match(/^\/I0 (\d+ 0) R$/m)?.[1];
    const image = imageId && new RegExp(`^${imageId} obj\\n<<\\n([\\s\\S]+?)\\n>>\\nstream\\n`, 'm').exec(pdf);
    if (!image) throw new Error('Missing map image stream in downloaded PDF');
    const [, dictionary] = image;
    const field = (name: string) => Number(dictionary.match(new RegExp(`^/${name} (\\d+)$`, 'm'))?.[1]);
    const width = field('Width'), height = field('Height'), length = field('Length');
    expect(dictionary).toContain('/Subtype /Image');
    expect(dictionary).toContain('/ColorSpace /DeviceRGB');
    expect(field('BitsPerComponent')).toBe(8);
    const start = image.index + image[0].length;
    const stream = bytes.subarray(start, start + length);
    expect(stream.length).toBe(length);
    let rgb: Buffer;
    if (encoding === 'fast') {
        expect(dictionary).toContain('/Filter /FlateDecode');
        expect(dictionary).toContain(`/Predictor 11 /Colors 3 /BitsPerComponent 8 /Columns ${width}`);
        rgb = decodeFastRgb(stream, width, height);
    } else {
        expect(dictionary).not.toContain('/Filter');
        expect(length).toBe(width * height * 3);
        rgb = stream;
    }
    const raster = { width, height, rgb };
    expect(Math.abs(mapHeight / mapWidth * width - height), 'map is painted without stretching').toBeLessThan(2);
    return { raster, margins, mmPerPixel: { x: mapWidth / width, y: mapHeight / height } };
}
