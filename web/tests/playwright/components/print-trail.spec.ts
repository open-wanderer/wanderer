import { readFile } from 'node:fs/promises';
import { expect, test, type Download, type Page, type Request } from '@playwright/test';
import { detailTilePath, ink, openPrintTrail, startPrintTrailFixture } from './print-trail-fixture';
import {
    cameraCues, expectFullTrack, findInk, fingerprint, mapCanvas, observeMapEncodings, readMapRaster, readPdfMap, type Raster,
} from './print-trail-raster';

test.use({
    viewport: { width: 1600, height: 1400 },
    deviceScaleFactor: 1,
    locale: 'en-US',
    reducedMotion: 'reduce',
    launchOptions: { args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'] },
});
test.describe.configure({ timeout: 75_000 });

let fixture: Awaited<ReturnType<typeof startPrintTrailFixture>>;
test.beforeAll(async () => { fixture = await startPrintTrailFixture(); });
test.afterAll(async () => { await fixture?.close(); });

const paperSize = (page: Page) => page.locator('.print-details select:has(option[value="a4"])');
const orientation = (page: Page) => page.locator('.print-details select:has(option[value="portrait"])');
const printResolution = (page: Page) => page.getByLabel('Print resolution', { exact: true });
const description = (page: Page) => page.locator('#description-checkbox');
const printButton = (page: Page) => page.getByRole('button', { name: 'Print!', exact: true });
const profileChart = (page: Page) => page.locator('#elevation-profile-chart');
const endMarker = (page: Page) => page.locator('#paper .maplibregl-marker .fa-flag-checkered');
const a4 = [210, 297] as const;
const a4Landscape = [297, 210] as const;
const letter = [215.9, 279.4] as const;
const rasterSize = ({ width, height }: Raster) => `${width}x${height}`;

async function expectPreviewSize(page: Page, paperMm: readonly [number, number]) {
    await expect.poll(() => page.locator('#paper').evaluate(paper => [paper.clientWidth, paper.clientHeight]))
        .toEqual(paperMm.map(mm => Math.round(mm * 96 / 25.4)));
    await expect.poll(() => mapCanvas(page).evaluate((canvas: HTMLCanvasElement) => {
        const { clientWidth, clientHeight } = canvas.closest('.maplibregl-map')!;
        return {
            landscape: clientWidth > clientHeight,
            cssFits: canvas.clientWidth === clientWidth && canvas.clientHeight === clientHeight,
            bitmapFits: canvas.width === clientWidth && canvas.height === clientHeight,
        };
    }), { message: 'canvas follows the resized map container and orientation at DPR 1' })
        .toEqual({ landscape: paperMm[0] > paperMm[1], cssFits: true, bitmapFits: true });
}

async function waitForRaster(page: Page, message: string, ready: (raster: Raster) => boolean) {
    let raster: Raster;
    await expect.poll(async () => {
        raster = await readMapRaster(page);
        return ready(raster);
    }, { message, timeout: 8_000 }).toBe(true);
    return raster!;
}

function waitForTrailInk(page: Page, visible: boolean) {
    return waitForRaster(page, `blue trail stroke is ${visible ? 'painted' : 'hidden'}`,
        raster => !!findInk(raster, 'trail') === visible);
}

async function paintedPreview(page: Page) {
    await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
    return readMapRaster(page);
}

async function holdDetailTile(page: Page) {
    let requested = false;
    const release = Promise.withResolvers<void>();
    await page.route(fixture.origin + detailTilePath, async route => {
        requested = true;
        await release.promise;
        await route.fallback();
    });
    return { requested: () => requested, release: release.resolve };
}

async function zoomOutToHeldTile(page: Page, requested: () => boolean) {
    const fitted = await waitForRaster(page, 'the fitted map and trail are painted before zooming out',
        raster => !!cameraCues(raster) && !!findInk(raster, 'trail'));
    await mapCanvas(page).focus();
    await page.keyboard.press('-');
    await waitForCues(page, 'the zoomed-out camera is painted', cues => cues.span < cameraCues(fitted)!.span * 0.7);
    await expect.poll(requested, { message: 'MapLibre requested the held tile before export' }).toBe(true);
    const raster = await waitForTrailInk(page, true);
    expect(findInk(raster, ink.detail), 'the tile is still withheld').toBeUndefined();
}

async function expectShortcutsWork(page: Page) {
    await mapCanvas(page).focus();
    await page.keyboard.down('m');
    await waitForTrailInk(page, false);
    await page.keyboard.up('m');
    await waitForTrailInk(page, true);
    await page.keyboard.press('p');
    await expect(profileChart(page)).toBeHidden();
    await page.keyboard.press('p');
    await expect(profileChart(page)).toBeVisible();
}

type Cues = NonNullable<ReturnType<typeof cameraCues>>;

async function waitForCues(page: Page, message: string, ready: (cues: Cues) => boolean = () => true) {
    const raster = await waitForRaster(page, message, raster => {
        const cues = cameraCues(raster);
        return !!cues && ready(cues);
    });
    return cameraCues(raster)!;
}

async function pitchWithKeyboard(page: Page) {
    const flat = await waitForCues(page, 'initial basemap landmarks');
    await mapCanvas(page).focus();
    await page.keyboard.press('Shift+ArrowUp');
    const first = await waitForCues(page, 'first upward tilt narrows the far landmark',
        cues => cues.perspective < flat.perspective - 0.01);
    await page.keyboard.press('Shift+ArrowUp');
    return waitForCues(page, 'second upward tilt narrows it further',
        cues => cues.perspective < first.perspective - 0.01);
}

async function chooseCamera(page: Page, zoomIn = false) {
    const pitched = await pitchWithKeyboard(page);
    await page.keyboard.press(zoomIn ? '=' : '-');
    const zoomed = await waitForCues(page, 'zoom changes the spacing between the landmarks',
        cues => zoomIn ? cues.span > pitched.span * 1.5 : cues.span < pitched.span * 0.7);
    await page.keyboard.press('ArrowRight');
    const panned = await waitForCues(page, 'panning east moves the landmarks to the left',
        cues => cues.x < zoomed.x - 50);
    await page.keyboard.press('Shift+ArrowRight');
    await waitForCues(page, 'rotation turns the axis between the landmarks',
        cues => Math.abs(cues.angle - panned.angle) > 8);
    return readMapRaster(page);
}

function expectSameLandmarks(
    image: Raster,
    reference: Raster,
    names: readonly (keyof typeof ink)[] = ['north', 'south', 'start', 'middle', 'end'],
) {
    // Compare positions and extents in the reference frame's pixels, not
    // bitmap hashes: antialiasing and tile detail can change with DPR.
    const sx = reference.width / image.width, sy = reference.height / image.height;
    for (const name of names) {
        const actual = findInk(image, ink[name]);
        const expected = findInk(reference, ink[name]);
        if (!actual || !expected) throw new Error(`Missing ${name} landmark in map comparison`);
        const delta = Math.max(
            Math.abs(actual.left * sx - expected.left),
            Math.abs((actual.right + 1) * sx - (expected.right + 1)),
            Math.abs(actual.top * sy - expected.top),
            Math.abs((actual.bottom + 1) * sy - (expected.bottom + 1)),
        );
        expect(delta, `${name} landmark bounds in reference pixels`).toBeLessThanOrEqual(2);
    }
}

type PdfMap = Awaited<ReturnType<typeof readPdfMap>>;

function expectPrintScale({ raster, mmPerPixel }: PdfMap, preview: Raster, ppi = 300) {
    const pixelsPerCssPixel = raster.width / preview.width;
    expect(raster.width, `PDF embeds the ${ppi} ppi map`).toBe(Math.round(raster.width * mmPerPixel.x * ppi / 25.4));
    expect(pixelsPerCssPixel, 'print encoding is wider than the preview').toBeGreaterThan(1);
    expect(mmPerPixel.x * pixelsPerCssPixel).toBeCloseTo(25.4 / 96, 3);
    expect(mmPerPixel.y * raster.height / preview.height).toBeCloseTo(25.4 / 96, 3);
    return pixelsPerCssPixel;
}

async function expectEncodedScene(page: Page, index: number, preview: Raster, embedded: Raster) {
    const backup = await readMapRaster(page, index);
    const print = await readMapRaster(page, index + 1);
    expect([rasterSize(backup), rasterSize(print)], 'native preview and high-resolution PNG dimensions')
        .toEqual([rasterSize(preview), rasterSize(embedded)]);
    expectSameLandmarks(backup, preview);
    expectSameLandmarks(print, preview);
    // These two are the same DPR: the lossless FAST stream must hold the
    // native high-resolution RGB samples, not a resized preview.
    expect(embedded.rgb.equals(print.rgb), 'PDF embeds the native high-resolution PNG').toBe(true);
}

function expectRefittedMap({ raster, mmPerPixel, margins }: PdfMap, pixelsPerCssPixel: number) {
    const cues = cameraCues(raster);
    if (!cues) throw new Error('Missing north or south landmark in refitted PDF map');
    // The rectangles span the same longitudes. Allow one CSS pixel of
    // rounding, even though the PDF contains the high-resolution bitmap.
    expect(cues.widthDifference / pixelsPerCssPixel, 'equal-width landmarks in the flat PDF map (CSS px)')
        .toBeLessThanOrEqual(1);
    const { stroke, references } = expectFullTrack(raster, pixelsPerCssPixel);
    const inset = (left: number, top: number, right: number, bottom: number) => [
        left * mmPerPixel.x, top * mmPerPixel.y,
        (raster.width - 1 - right) * mmPerPixel.x, (raster.height - 1 - bottom) * mmPerPixel.y,
    ];
    // The 4 mm fit padding is to the track centerline, not the edge of the ink.
    for (const { x, y } of references) {
        expect(Math.min(...inset(x, y, x, y)), 'GPX reference inset within printed map (mm)').toBeGreaterThanOrEqual(3.8);
    }
    const trackInset = inset(stroke.left, stroke.top, stroke.right, stroke.bottom);
    expect(Math.min(...trackInset), 'blue ink inset within printed map (mm)').toBeGreaterThanOrEqual(3.25);
    const paperInset = [margins.left, margins.top, margins.right, margins.bottom];
    expect(Math.min(...trackInset.map((value, i) => value + paperInset[i])), 'track inset from paper edges (mm)').toBeGreaterThan(11);
}

test('refits the cropped trail before exporting immediate orientation and paper-size changes', async ({ page }) => {
    await openPrintTrail(page, fixture.origin);
    await expect(paperSize(page)).toHaveValue('a4');
    await orientation(page).selectOption('landscape');
    await expectPreviewSize(page, a4Landscape);
    const encodings = await observeMapEncodings(page);
    const sizes: string[] = [];

    for (const [select, value, paper] of [
        [orientation(page), 'portrait', a4],
        [paperSize(page), 'letter', letter],
    ] as const) {
        const fitted = await waitForRaster(page, 'the trail and its references are rendered in the fitted preview',
            raster => (['trail', ink.start, ink.middle, ink.end] as const).every(color => !!findInk(raster, color)));
        expectFullTrack(fitted);
        const fromLandscape = value === 'portrait';
        if (!fromLandscape) {
            expect(cameraCues(fitted)?.widthDifference, 'flat portrait precondition at DPR 1').toBeLessThanOrEqual(1);
        }
        const pitched = await pitchWithKeyboard(page);
        if (fromLandscape) {
            // In the tight fit, the pitched endpoint disk touches the edge.
            // Zoom out for the full pitched view, then zoom in twice to crop.
            await page.keyboard.press('-');
            const wider = await waitForCues(page, 'the pitched landscape trail is zoomed out',
                cues => cues.span < pitched.span * 0.7);
            expect(wider.perspective, 'the wider landscape view is still pitched').toBeLessThan(1);
            expectFullTrack(await readMapRaster(page));
        }
        await page.keyboard.press(fromLandscape ? 'Shift+=' : '=');
        await waitForRaster(page, 'zoomed view visibly cuts off the trail at the canvas edge', raster => {
            const stroke = findInk(raster, 'trail');
            return !!stroke && (stroke.top === 0 || stroke.bottom === raster.height - 1) &&
                (!findInk(raster, ink.start) || !findInk(raster, ink.end));
        });

        // Settings are disabled and the preview is inert during capture. Only
        // the print button is meant to keep focus through the export.
        const button = printButton(page);
        await button.focus();
        const [download] = await Promise.all([
            page.waitForEvent('download', { timeout: 12_000 }),
            select.evaluate((element: HTMLSelectElement, value) => {
                element.value = value;
                element.dispatchEvent(new Event('change', { bubbles: true }));
                // Native select and button, in the same task: no Svelte tick or
                // browser frame between changing the setting and asking to print.
                document.querySelector<HTMLButtonElement>('.print-details button')!.click();
            }, value),
        ]);
        await expect(select).toHaveValue(value);
        await expect(button).toBeFocused();
        await expect(description(page)).toBeEnabled();
        await expectPreviewSize(page, paper);
        const pdf = await readPdfMap(download, paper, 'fast');
        const preview = await waitForRaster(page, 'refitted preview is painted at live DPR',
            raster => !!findInk(raster, ink.middle));
        expectRefittedMap(pdf, expectPrintScale(pdf, preview));
        const encodeIndex = sizes.length;
        sizes.push(rasterSize(preview), rasterSize(pdf.raster));
        await expect(encodings).toHaveAttribute('data-fixture-map-encodes', sizes.join(','));
        await expectEncodedScene(page, encodeIndex, preview, pdf.raster);
    }
});

test('ignores map shortcuts started during export, including releases after download', async ({ page }) => {
    await openPrintTrail(page, fixture.origin);
    const tile = await holdDetailTile(page);
    const button = printButton(page);
    const downloads: Download[] = [];
    page.on('download', download => downloads.push(download));
    const encodings = await observeMapEncodings(page);

    try {
        await zoomOutToHeldTile(page, tile.requested);
        // An unmatched m release must not rebuild the trail even if the map
        // would look identical after the rebuild.
        await endMarker(page).evaluate(marker => { marker.dataset.fixtureOriginal = 'true'; });
        await button.focus();
        await page.keyboard.press('Enter');
        await expect(button).toHaveAttribute('aria-busy', 'true');

        await page.keyboard.down('m');
        await page.keyboard.down('p');
        const during = await paintedPreview(page);
        await expect(button).toHaveAttribute('aria-busy', 'true');
        await expect(encodings).not.toHaveAttribute('data-fixture-map-encodes', /.+/);
        expect.soft(findInk(during, 'trail'), 'm must not hide the rendered trail during export').toBeDefined();
    } finally {
        tile.release();
    }

    await expect.poll(() => downloads.length, { timeout: 12_000 }).toBe(1);
    await expect(button).toHaveAttribute('aria-busy', 'false');
    // A repeated keydown is still part of the blocked gesture.
    await page.keyboard.down('m');
    await page.keyboard.down('p');
    expect.soft(findInk(await paintedPreview(page), 'trail'), 'held m must not replay after export').toBeDefined();
    await page.keyboard.up('m');
    await page.keyboard.up('p');
    expect.soft(await profileChart(page).isVisible(), 'held p must not toggle on release after export').toBe(true);

    await expectPreviewSize(page, a4);
    const preview = await waitForRaster(page, 'the restored preview is painted with the released tile',
        raster => !!findInk(raster, ink.detail) && !!cameraCues(raster));
    const pdf = await readPdfMap(downloads[0], a4, 'fast');
    expectFullTrack(pdf.raster, expectPrintScale(pdf, preview));
    expect(findInk(pdf.raster, ink.detail), 'the PDF map includes the released tile').toBeDefined();
    await expect(encodings).toHaveAttribute('data-fixture-map-encodes', `${rasterSize(preview)},${rasterSize(pdf.raster)}`);
    await expectEncodedScene(page, 0, preview, pdf.raster);
    await expect(endMarker(page)).toHaveAttribute('data-fixture-original', 'true');
    await expectShortcutsWork(page);
    expect(downloads).toHaveLength(1);
});

test('cancels p held from before export until after download', async ({ page }) => {
    await openPrintTrail(page, fixture.origin);
    await waitForTrailInk(page, true);
    await mapCanvas(page).focus();
    await page.keyboard.down('p');
    const button = printButton(page);
    await button.focus();
    await Promise.all([
        page.waitForEvent('download', { timeout: 12_000 }),
        page.keyboard.press('Enter'),
    ]);
    await expect(button).toHaveAttribute('aria-busy', 'false');

    // No repeated keydown: this release belongs to the pre-export press.
    await page.keyboard.up('p');
    const chart = profileChart(page);
    await expect(chart, 'releasing p held across export must not toggle the chart').toBeVisible();
    await page.keyboard.press('p');
    await expect(chart).toBeHidden();
    await page.keyboard.press('p');
    await expect(chart).toBeVisible();
});

test('ignores key events without a key from a print form control', async ({ page }) => {
    await openPrintTrail(page, fixture.origin);
    const control = description(page);
    await control.focus();
    const errors = await control.evaluate(element => {
        const errors: string[] = [];
        const record = (event: ErrorEvent) => { errors.push(event.message); };
        window.addEventListener('error', record);
        try {
            // A plain Event can reach the window handler without a key.
            element.dispatchEvent(new Event('keydown', { bubbles: true }));
            element.dispatchEvent(new Event('keyup', { bubbles: true }));
            return errors;
        } finally {
            window.removeEventListener('error', record);
        }
    });
    expect(errors).toEqual([]);
    await expect(profileChart(page)).toBeVisible();
});

test('restores a held trail before capture and resumes shortcuts after a failed export', async ({ page }) => {
    await openPrintTrail(page, fixture.origin);
    const tile = await holdDetailTile(page);
    const button = printButton(page);
    const chart = profileChart(page);
    const paper = page.locator('#paper');
    const downloads: Download[] = [];
    const pageErrors: string[] = [];
    page.on('download', download => downloads.push(download));
    page.on('pageerror', error => pageErrors.push(error.message));

    try {
        await zoomOutToHeldTile(page, tile.requested);
        await description(page).focus();
        await page.keyboard.down('m');
        await page.keyboard.press('p');
        expect(findInk(await paintedPreview(page), 'trail'), 'm is ignored on an input').toBeDefined();
        await expect(chart).toBeVisible();
        await page.keyboard.up('m');

        await mapCanvas(page).focus();
        await page.keyboard.down('m');
        await waitForTrailInk(page, false);
        await page.keyboard.down('p');
        await button.focus();
        await page.keyboard.press('Enter');
        await expect(button).toHaveAttribute('aria-busy', 'true');
        expect.soft(await endMarker(page).isVisible(), 'the held trail is restored before m is released').toBe(true);

        await page.keyboard.up('m');
        await page.keyboard.up('p');
        expect.soft(await chart.isVisible(), 'p released during export must not hide the profile').toBe(true);
        await waitForTrailInk(page, true);
        await expect(button).toHaveAttribute('aria-busy', 'true');
        // Make the preview unavailable to export without resizing the live map.
        await paper.evaluate(element => { element.id = 'fixture-unavailable-paper'; });
    } finally {
        tile.release();
    }

    try {
        await expect(page.getByText('Error printing map', { exact: true })).toBeVisible();
        await expect(button).toHaveAttribute('aria-busy', 'false');
    } finally {
        await page.locator('#fixture-unavailable-paper').evaluate(element => { element.id = 'paper'; });
    }
    await waitForTrailInk(page, true);
    await expect(chart).toBeVisible();
    await expectShortcutsWork(page);
    expect(downloads).toHaveLength(0);
    expect(pageErrors).toEqual([]);
});

test('keeps keyboard focus and the chosen camera while exporting only once', async ({ page }) => {
    await openPrintTrail(page, fixture.origin);
    const tileUrl = fixture.origin + detailTilePath;
    let requested = false;
    const release = Promise.withResolvers<void>();
    await page.route(tileUrl, async route => {
        requested = true;
        await release.promise;
        await route.fallback(); // allow the tile request to reach the local fixture server
    });

    const downloads: Download[] = [];
    page.on('download', download => downloads.push(download));
    const printErrors: string[] = [];
    page.on('pageerror', error => printErrors.push(error.message));
    page.on('console', message => {
        if (message.type() === 'error' && /\/print\/(?:\+|%2B)page\.svelte(?:[?#]|$)/i.test(message.location().url)) {
            printErrors.push(message.text());
        }
    });
    let chosen: Raster;
    try {
        chosen = await chooseCamera(page);
        await expect.poll(() => requested, { message: 'MapLibre requested the held tile' }).toBe(true);
        expect(findInk(chosen, ink.detail), 'the requested tile is still withheld').toBeUndefined();

        const button = printButton(page);
        const encodings = await observeMapEncodings(page);
        await expect(printResolution(page)).toHaveValue('print-quality');
        await description(page).focus();
        await page.keyboard.press('Tab');
        await expect(page.locator('#waypoints-checkbox')).toBeFocused();
        await page.keyboard.press('Tab');
        await expect(button).toBeFocused();
        await button.evaluate(element => element.addEventListener('click', event => {
            if (event instanceof MouseEvent && event.isTrusted && event.detail === 0) {
                element.dataset.fixtureKeyClicks = String(Number(element.dataset.fixtureKeyClicks ?? '0') + 1);
            }
        }));

        await page.keyboard.press('Enter');
        await expect(paperSize(page)).toBeDisabled();
        await expect(orientation(page)).toBeDisabled();
        await expect(printResolution(page)).toBeDisabled();
        await expect(page.locator('#paper')).toHaveJSProperty('inert', true);
        // A newly disabled native element may not lose focus until paint.
        await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        await expect(button).toBeFocused();
        await expect(button).toHaveAccessibleName('Print!');
        await expect(button).toHaveAttribute('aria-busy', 'true');
        await expect(button).toHaveAttribute('aria-disabled', 'true');
        await expect(button).toHaveAttribute('type', 'button');
        await expect(button).toHaveJSProperty('disabled', false);

        // Real keyboard input reaches the focused native button even while
        // Playwright's locator click would be blocked by aria-disabled.
        await page.keyboard.press('Space');
        await expect(button).toHaveAttribute('data-fixture-key-clicks', '2');
        await expect(button).toHaveAttribute('aria-busy', 'true');
        expect(downloads).toHaveLength(0);
        await expect(encodings).not.toHaveAttribute('data-fixture-map-encodes', /.+/);
    } finally {
        release.resolve();
    }

    await expect.poll(() => downloads.length, { timeout: 12_000 }).toBe(1);
    const button = printButton(page);
    await expect(button).toBeEnabled();
    await expect(button).toHaveAttribute('aria-busy', 'false');
    await expect(button).toHaveAttribute('aria-disabled', 'false');
    await expect(button).toBeFocused();
    await expect(button).toHaveAccessibleName('Print!');
    await expect(printResolution(page)).toBeEnabled();
    await expect(printResolution(page)).not.toHaveAttribute('aria-describedby');
    await expect(page.locator('#paper')).toHaveJSProperty('inert', false);

    await expectPreviewSize(page, a4);
    const pdf = await readPdfMap(downloads[0], a4, 'fast');
    const after = await waitForRaster(page, 'restored preview is painted with the released tile',
        raster => !!findInk(raster, ink.detail) && !!cameraCues(raster));
    expectFullTrack(pdf.raster, expectPrintScale(pdf, after));
    expect(findInk(pdf.raster, ink.detail), 'the released tile is painted in the PDF').toBeDefined();
    expect(cameraCues(after), 'camera cues before and after export').toEqual(cameraCues(chosen));
    // Keep listening for a second export through the bounded capture waits.
    await expect(page.waitForEvent('download', { timeout: 4500 })).rejects.toThrow(/Timeout/);
    expect(downloads).toHaveLength(1);
    expect(printErrors).toEqual([]);
    await expect(mapCanvas(page), 'exactly one preview PNG and one wider print PNG')
        .toHaveAttribute('data-fixture-map-encodes', `${rasterSize(after)},${rasterSize(pdf.raster)}`);
    await expectEncodedScene(page, 0, chosen, pdf.raster);
});

function watchSettledMapRaster(page: Page) {
    const pendingTiles = new Set<Request>();
    const tilePrefix = `${fixture.origin}/fixture-tiles/base/`;
    let previous: string | undefined;
    page.on('request', request => {
        if (request.url().startsWith(tilePrefix)) pendingTiles.add(request);
    });
    const finishTile = (request: Request) => {
        if (pendingTiles.delete(request)) previous = undefined;
    };
    page.on('requestfinished', finishTile);
    page.on('requestfailed', finishTile);

    return (message: string) => {
        // Landmarks can settle before the tiles or grid. Require two matching
        // painted samples after local tile I/O before taking a reference hash.
        previous = undefined;
        return waitForRaster(page, message, raster => {
            const current = pendingTiles.size === 0 && cameraCues(raster) ? fingerprint(raster) : undefined;
            const settled = current !== undefined && current === previous;
            previous = current;
            return settled;
        });
    };
}

async function expectPrintControlsRestored(page: Page) {
    const button = printButton(page);
    await expect(button).toHaveAttribute('aria-busy', 'false');
    await expect(button).toBeEnabled();
    await expect(page.locator('#paper')).toHaveJSProperty('inert', false);
    for (const control of [paperSize(page), orientation(page), printResolution(page),
        page.getByLabel('Grid', { exact: true }), description(page), page.locator('#waypoints-checkbox')]) {
        await expect(control).toBeEnabled();
    }
}

async function expectProfileExportError(page: Page) {
    await Promise.all([
        expect(page.waitForEvent('download', { timeout: 10_000 })).rejects.toThrow(/Timeout/),
        page.waitForEvent('console', {
            predicate: message => message.type() === 'error' &&
                message.text().includes('Unable to render elevation profile at print resolution'),
            timeout: 10_000,
        }),
        page.getByText('Error printing map', { exact: true }).waitFor({ state: 'visible', timeout: 10_000 }),
        printButton(page).click(),
    ]);
    await expectPrintControlsRestored(page);
}

async function expectPrintDownload(page: Page, path: string, {
    preview, ppi, paper = a4, hasProfile = false,
}: { preview: Raster; ppi: number; paper?: readonly [number, number]; hasProfile?: boolean }) {
    const [download] = await Promise.all([
        page.waitForEvent('download', { timeout: 12_000 }),
        printButton(page).click(),
    ]);
    await download.saveAs(path);
    const pdf = await readFile(path, 'latin1');
    expect(pdf.trimEnd().endsWith('%%EOF')).toBe(true);
    expect([...pdf.matchAll(/^<<\/Type \/Page$/gm)]).toHaveLength(1);
    const [content] = pdf.split('\nendstream\n', 1);
    const images = [...content.matchAll(/^([\d.]+) 0 0 ([\d.]+) [-\d.]+ [-\d.]+ cm\n\/I(\d+) Do$/gm)];
    // The profile, if shown, is painted between the QR code and the logo.
    expect(images.map(image => image[3])).toEqual(hasProfile ? ['0', '1', '2', '3'] : ['0', '1', '2']);
    expect(Number(images[1][1]) * 25.4 / 72).toBeCloseTo(24);
    expect(Number(images.at(-1)![1]) * 25.4 / 72).toBeCloseTo(32);
    if (hasProfile) {
        expect(Number(images[2][1]), 'painted profile width').toBeGreaterThan(0);
        expect(Number(images[2][2]), 'painted profile height').toBeGreaterThan(0);
    }

    const map = await readPdfMap(download, paper, 'fast');
    const pixelsPerCssPixel = expectPrintScale(map, preview, ppi);
    await expectPrintControlsRestored(page);
    await expect(page.getByText('Error printing map', { exact: true })).toBeHidden();
    return { raster: map.raster, pixelsPerCssPixel };
}

test('resizes the no-GPX print preview without moving the camera and exports without a profile', async ({ page }, testInfo) => {
    const settledRaster = watchSettledMapRaster(page);
    await openPrintTrail(page, fixture.origin, false);
    await chooseCamera(page, true);
    const chosen = await settledRaster('the chosen raster settles after its base tiles finish');
    const before = cameraCues(chosen)!;
    await orientation(page).selectOption('landscape');
    await expectPreviewSize(page, a4Landscape);
    const landscape = await settledRaster('both landmarks are visible in the settled landscape raster');
    const after = cameraCues(landscape)!;
    // The shorter sheet accentuates perspective, without shifting or turning
    // the rendered axis between the landmarks in canvas-centered pixels.
    expect(before.perspective - after.perspective, 'pitch survives the first resize').toBeGreaterThan(0.02);
    expect(before.perspective - after.perspective).toBeLessThan(0.07);
    expect(Math.abs(after.angle - before.angle), 'bearing stays the same').toBeLessThan(1.5);
    expect(Math.abs(after.span - before.span), 'landmark spacing is maintained').toBeLessThan(10);
    expect(Math.abs(after.x - before.x), 'east/west position is maintained').toBeLessThan(8);
    expect(Math.abs(after.y - before.y), 'north/south position is maintained').toBeLessThan(8);

    const profile = page.locator('#elevation-profile');
    await expect(profile).toHaveCSS('display', 'none');
    await expect(page.locator('#ruler text').first()).toBeAttached();
    await expect.poll(() => page.locator('#qrcode').evaluate((image: HTMLImageElement) => image.naturalWidth)).toBeGreaterThan(0);
    await page.evaluate(async () => {
        const logo = new Image();
        logo.src = '/imgs/logo_text_dark.png';
        await logo.decode();
    });
    const downloads: Download[] = [];
    page.on('download', download => downloads.push(download));
    const { raster } = await expectPrintDownload(page, testInfo.outputPath('no-gpx.pdf'), {
        preview: landscape, ppi: 300, paper: a4Landscape,
    });
    expect(downloads).toHaveLength(1);
    expectSameLandmarks(raster, landscape, ['north', 'south']);
    expect(findInk(raster, 'trail'), 'no trail in the metadata-only map').toBeUndefined();
    await expect(profile).toHaveCSS('display', 'none');
    await expectPreviewSize(page, a4Landscape);
    await expect.poll(async () => fingerprint(await readMapRaster(page)), { message: 'landscape raster after export' })
        .toBe(fingerprint(landscape));

    await orientation(page).selectOption('portrait');
    await expectPreviewSize(page, a4);
    await expect.poll(async () => fingerprint(await readMapRaster(page))).toBe(fingerprint(chosen));
});

test('omits a GPX profile only while hidden with the map control', async ({ page }, testInfo) => {
    const settledRaster = watchSettledMapRaster(page);
    await openPrintTrail(page, fixture.origin);
    const profile = page.locator('#elevation-profile');
    const chart = profile.locator('canvas');
    const toggle = page.locator('#paper button:has(.fa-chart-line)');
    // The canvas mounts before the GPX is loaded and the control shows its profile.
    await expect(page.locator('#paper .maplibregl-marker .fa-flag-checkered')).toBeVisible();
    await settledRaster('the fitted GPX map is painted before using the profile control');
    await expect(chart).toBeVisible();
    await toggle.click();
    await expect(profile).toHaveCSS('display', 'none');
    await printResolution(page).selectOption('compact');
    await expectPreviewSize(page, a4);
    const hiddenPreview = await settledRaster('the preview settles with the profile hidden');
    const downloads: Download[] = [];
    page.on('download', download => downloads.push(download));

    const hidden = await expectPrintDownload(page, testInfo.outputPath('hidden-profile.pdf'), {
        preview: hiddenPreview, ppi: 150,
    });
    expect(downloads).toHaveLength(1);
    expectFullTrack(hidden.raster, hidden.pixelsPerCssPixel);
    expectSameLandmarks(hidden.raster, hiddenPreview);
    await expect(profile).toHaveCSS('display', 'none');
    await expectPreviewSize(page, a4);
    await expect.poll(async () => fingerprint(await readMapRaster(page))).toBe(fingerprint(hiddenPreview));

    await toggle.click();
    await expect(chart).toBeVisible();
    await expectPreviewSize(page, a4);
    const shownPreview = await settledRaster('the preview settles with the profile shown');
    const shown = await expectPrintDownload(page, testInfo.outputPath('shown-profile.pdf'), {
        preview: shownPreview, ppi: 150, hasProfile: true,
    });
    expect(downloads).toHaveLength(2);
    expectFullTrack(shown.raster, shown.pixelsPerCssPixel);
    expectSameLandmarks(shown.raster, shownPreview);
    await expect(chart).toBeVisible();
    await expectPreviewSize(page, a4);
    await expect.poll(async () => fingerprint(await readMapRaster(page))).toBe(fingerprint(shownPreview));
});

test('fails export when the shown elevation profile has invalid dimensions', async ({ page }) => {
    const settledRaster = watchSettledMapRaster(page);
    await openPrintTrail(page, fixture.origin);
    await pitchWithKeyboard(page);
    const profile = page.locator('#elevation-profile');
    const chart = profile.locator('canvas');
    await expect(chart).toBeVisible();
    // Invalidate the chart box without hiding the profile via the map control.
    await chart.evaluate(canvas => { canvas.style.setProperty('width', '0px', 'important'); });
    await expect.poll(() => chart.evaluate(canvas => canvas.getBoundingClientRect().width)).toBe(0);
    await expect(profile).not.toHaveCSS('display', 'none');
    await expectPreviewSize(page, a4);
    const before = await settledRaster('the pitched preview settles before the failed export');

    await expectProfileExportError(page);
    await expectPreviewSize(page, a4);
    await expect(profile).not.toHaveCSS('display', 'none');
    await expect.poll(() => chart.evaluate(canvas => canvas.getBoundingClientRect().width)).toBe(0);
    await expect.poll(async () => fingerprint(await readMapRaster(page))).toBe(fingerprint(before));
});
