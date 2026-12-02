import { expect, test, type Download, type Page, type Request } from '@playwright/test';
import { detailTilePath, ink, openPrintTrail, startPrintTrailFixture } from './print-trail-fixture';
import {
    cameraCues, expectFullTrack, findInk, fingerprint, mapCanvas, previewRaster, readPdfMap, type Raster,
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
const description = (page: Page) => page.locator('#description-checkbox');
const printButton = (page: Page) => page.getByRole('button', { name: 'Print!', exact: true });
const profileChart = (page: Page) => page.locator('#elevation-profile-chart');
const endMarker = (page: Page) => page.locator('#paper .maplibregl-marker .fa-flag-checkered');
const a4 = [210, 297] as const;
const a4Landscape = [297, 210] as const;
const letter = [215.9, 279.4] as const;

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
        raster = await previewRaster(page);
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
    return previewRaster(page);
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
    return previewRaster(page);
}

async function observeMapEncodings(page: Page) {
    const canvas = mapCanvas(page);
    await canvas.evaluate((element: HTMLCanvasElement) => {
        const encode = element.toDataURL;
        const dimensions: string[] = [];
        // Observe only this DOM canvas's encodes. Return the native PNG unchanged.
        element.toDataURL = function (this: HTMLCanvasElement, ...args) {
            const png = encode.apply(this, args);
            dimensions.push(`${this.width}x${this.height}`);
            this.dataset.fixtureMapEncodes = dimensions.join(',');
            return png;
        };
    });
    return canvas;
}

function expectSameRaster(actual: Raster, expected: Raster) {
    expect([actual.width, actual.height]).toEqual([expected.width, expected.height]);
    expect(fingerprint(actual), 'painted PDF raster agrees with the settled preview').toBe(fingerprint(expected));
}

async function expectRefittedPdf(download: Download, paperMm: readonly [number, number]) {
    const pdf = await readPdfMap(download, paperMm);
    const { raster, mmPerPixel, margins } = pdf;
    // The rectangles span the same longitudes. Allow one pixel of rounding
    // in the flat DPR 1 raster, not the narrowing seen with retained pitch.
    expect(cameraCues(raster)?.widthDifference, 'equal-width landmarks in the flat PDF map (px)').toBeLessThanOrEqual(1);
    const { stroke, references } = expectFullTrack(raster);
    expect(mmPerPixel.x).toBeCloseTo(25.4 / 96, 3);
    expect(mmPerPixel.y).toBeCloseTo(25.4 / 96, 3);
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
    return raster;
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
        const pitched = await pitchWithKeyboard(page);
        const fromLandscape = value === 'portrait';
        if (fromLandscape) {
            // In the tight fit, the pitched endpoint disk touches the edge.
            // Zoom out for the full pitched view, then zoom in twice to crop.
            await page.keyboard.press('-');
            const wider = await waitForCues(page, 'the pitched landscape trail is zoomed out',
                cues => cues.span < pitched.span * 0.7);
            expect(wider.perspective, 'the wider landscape view is still pitched').toBeLessThan(1);
            expectFullTrack(await previewRaster(page));
        }
        await page.keyboard.press(fromLandscape ? 'Shift+=' : '=');
        await waitForRaster(page, 'zoomed view visibly cuts off the trail at the canvas edge', raster => {
            const stroke = findInk(raster, 'trail');
            return !!stroke && (stroke.top === 0 || stroke.bottom === raster.height - 1) &&
                (!findInk(raster, ink.start) || !findInk(raster, ink.end));
        });

        await description(page).focus();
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
        await expect(description(page)).toBeFocused();
        await expectPreviewSize(page, paper);
        const raster = await expectRefittedPdf(download, paper);
        expectSameRaster(raster, await previewRaster(page));
        sizes.push(`${raster.width}x${raster.height}`);
        await expect(encodings).toHaveAttribute('data-fixture-map-encodes', sizes.join(','));
    }
});

test('keeps keyboard focus and the chosen camera while exporting only once', async ({ page }) => {
    await openPrintTrail(page, fixture.origin);
    const tileUrl = fixture.origin + detailTilePath;
    let requested = false;
    const release = Promise.withResolvers<void>();
    await page.route(tileUrl, async route => {
        requested = true;
        await release.promise;
        await route.fallback(); // the normal local PNG response
    });

    const downloads: Download[] = [];
    page.on('download', download => downloads.push(download));
    let chosen: Raster;
    try {
        chosen = await chooseCamera(page);
        await expect.poll(() => requested, { message: 'MapLibre requested the held tile' }).toBe(true);
        expect(findInk(chosen, ink.detail), 'the requested tile is still withheld').toBeUndefined();

        const button = printButton(page);
        const encodings = await observeMapEncodings(page);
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

    const { raster } = await readPdfMap(downloads[0], a4);
    expectFullTrack(raster);
    expect(findInk(raster, ink.detail), 'the released tile is painted in the PDF').toBeDefined();
    const after = await previewRaster(page);
    expect(cameraCues(after), 'camera cues before and after export').toEqual(cameraCues(chosen!));
    expectSameRaster(raster, after);
    // Keep listening for a second export through the bounded map wait.
    await expect(page.waitForEvent('download', { timeout: 2500 })).rejects.toThrow(/Timeout/);
    expect(downloads).toHaveLength(1);
    await expect(mapCanvas(page)).toHaveAttribute('data-fixture-map-encodes', `${raster.width}x${raster.height}`);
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
        // Identity of the marker tells us whether an unmatched m release
        // rebuilt the trail layers even if the raster stayed the same.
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

    const { raster } = await readPdfMap(downloads[0], a4);
    expectFullTrack(raster);
    expect(findInk(raster, ink.detail), 'the PDF map includes the released tile').toBeDefined();
    await expect(encodings).toHaveAttribute('data-fixture-map-encodes', `${raster.width}x${raster.height}`);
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
            // Some browser-generated events named keydown/keyup have no key.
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
    page.on('download', download => downloads.push(download));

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
        // Make the preview unmeasurable so the real export takes its error path.
        await paper.evaluate(element => { element.style.display = 'none'; });
    } finally {
        tile.release();
    }

    try {
        await expect(page.getByText('Error printing map', { exact: true })).toBeVisible();
        await expect(button).toHaveAttribute('aria-busy', 'false');
    } finally {
        await paper.evaluate(element => { element.style.removeProperty('display'); });
    }
    await waitForTrailInk(page, true);
    await expect(chart).toBeVisible();
    await expectShortcutsWork(page);
    expect(downloads).toHaveLength(0);
});

test('resizes a print preview without GPX without changing its pitched camera', async ({ page }) => {
    const pendingTiles = new Set<Request>();
    const tilePrefix = `${fixture.origin}/fixture-tiles/base/`;
    page.on('request', request => {
        if (request.url().startsWith(tilePrefix)) pendingTiles.add(request);
    });
    const finishTile = (request: Request) => { pendingTiles.delete(request); };
    page.on('requestfinished', finishTile);
    page.on('requestfailed', finishTile);

    await openPrintTrail(page, fixture.origin, false);
    await chooseCamera(page, true);
    // The camera landmarks can settle before the basemap tiles or grid.
    // Anchor the exact round-trip hash to matching renders after local tile I/O.
    let previous: string | undefined;
    const chosen = await waitForRaster(page, 'the chosen raster settles after its base tiles finish', raster => {
        const current = pendingTiles.size === 0 ? fingerprint(raster) : undefined;
        const settled = current !== undefined && current === previous;
        previous = current;
        return settled;
    });
    const before = cameraCues(chosen)!;
    await orientation(page).selectOption('landscape');
    await expectPreviewSize(page, a4Landscape);
    const after = await waitForCues(page, 'both landmarks are visible on the wider paper');
    // The shorter sheet accentuates perspective, without shifting or turning
    // the rendered axis between the landmarks in canvas-centered pixels.
    expect(before.perspective - after.perspective, 'pitch survives the first resize').toBeGreaterThan(0.02);
    expect(before.perspective - after.perspective).toBeLessThan(0.07);
    expect(Math.abs(after.angle - before.angle), 'bearing stays the same').toBeLessThan(1.5);
    expect(Math.abs(after.span - before.span), 'landmark spacing is maintained').toBeLessThan(10);
    expect(Math.abs(after.x - before.x), 'east/west position is maintained').toBeLessThan(8);
    expect(Math.abs(after.y - before.y), 'north/south position is maintained').toBeLessThan(8);

    await orientation(page).selectOption('portrait');
    await expectPreviewSize(page, a4);
    await expect.poll(async () => fingerprint(await previewRaster(page))).toBe(fingerprint(chosen));
});
