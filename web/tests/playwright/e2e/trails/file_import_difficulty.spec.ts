import { randomInt, randomUUID } from 'node:crypto';
import type { APIResponse, Response } from '@playwright/test';
import { expect, test, type Page } from '../../fixtures';

test.beforeEach(async ({ context }) => {
    await context.route('https://api.dicebear.com/**', route => route.fulfill({
        contentType: 'image/svg+xml',
        body: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"/>',
    }));
});

function gpxForImport(name: string) {
    // An equatorial start skips reverse geocoding. Vary position and distance
    // to avoid duplicate matches across runs, even if an old index entry remains.
    const start = randomInt(-165_000_000, -110_000_000) / 1_000_000;
    const end = start + randomInt(1_500, 100_000) / 1_000_000;
    return `<?xml version="1.0"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
  <metadata><name>${name}</name></metadata>
  <trk><trkseg>
    <trkpt lat="0" lon="${start.toFixed(6)}"><ele>10</ele><time>2024-05-01T10:00:00Z</time></trkpt>
    <trkpt lat="0" lon="${end.toFixed(6)}"><ele>12</ele><time>2024-05-01T10:10:00Z</time></trkpt>
  </trkseg></trk>
</gpx>`;
}

function waitForUpload(page: Page) {
    return page.waitForResponse(response => new URL(response.url()).pathname === '/api/v1/trail/upload'
        && response.request().method() === 'PUT', { timeout: 45_000 });
}

async function assertStoredDifficulty(page: Page, upload: APIResponse | Response, name: string, difficulty: string) {
    expect(upload.ok(), await upload.text()).toBeTruthy();
    const result = await upload.json();

    try {
        expect(result).toMatchObject({ name, difficulty });
        const stored = await page.request.get(`/api/v1/trail/${result.id}`);
        expect(stored.ok(), await stored.text()).toBeTruthy();
        expect(await stored.json()).toMatchObject({ name, difficulty });
    } finally {
        const deleted = await page.request.delete(`/api/v1/trail/${result.id}`);
        await expect.soft(deleted).toBeOK();
    }
}

test('a direct API upload stores an explicitly supplied difficulty', async ({ page }) => {
    test.setTimeout(60_000); // Allow the optional elevation lookup to time out.
    const name = `API upload ${randomUUID()}`;
    const upload = await page.request.put('/api/v1/trail/upload', {
        multipart: {
            file: { name: 'track.gpx', mimeType: 'application/gpx+xml', buffer: Buffer.from(gpxForImport(name)) },
            difficulty: 'moderate',
            ignoreDuplicates: 'true',
        },
    });
    await assertStoredDifficulty(page, upload, name, 'moderate');
});

test('Create → From file uploads a GPX directly and stores no difficulty', async ({ page }) => {
    test.setTimeout(60_000); // Allow the optional elevation lookup to time out.
    await page.goto('/settings/profile', { waitUntil: 'networkidle' });
    const navbar = page.locator('.app-navbar');
    await navbar.getByRole('button', { name: 'Create', exact: true }).click();
    await navbar.getByRole('link', { name: 'From file', exact: true }).click();
    await expect(page).toHaveURL('/settings/export');

    const name = `File import ${randomUUID()}`;
    const [upload] = await Promise.all([
        waitForUpload(page),
        page.locator('#file-input').setInputFiles({
            name: `${name}.gpx`, mimeType: 'application/gpx+xml', buffer: Buffer.from(gpxForImport(name)),
        }),
    ]);
    await assertStoredDifficulty(page, upload, name, '');
    await expect(page).toHaveURL('/settings/export');
});

test('Create → From URL imports a GPX and stores no difficulty', async ({ page }) => {
    test.setTimeout(60_000);
    const name = `URL import ${randomUUID()}`;
    const url = 'https://example.com/track.gpx';
    // Stub just the external download; the modal, upload queue, and trail API are real.
    await page.route('**/api/v1/trail/download', async route => {
        expect(route.request().postDataJSON()).toEqual({ url });
        await route.fulfill({ contentType: 'application/gpx+xml', body: gpxForImport(name) });
    });

    await page.goto('/settings/profile', { waitUntil: 'networkidle' });
    const navbar = page.locator('.app-navbar');
    await navbar.getByRole('button', { name: 'Create', exact: true }).click();
    await navbar.getByRole('button', { name: 'From URL', exact: true }).click();
    const dialog = page.locator('dialog#url-import-modal');
    await dialog.locator('input[name="url"]').fill(url);
    const [upload] = await Promise.all([
        waitForUpload(page),
        dialog.getByRole('button', { name: 'Import', exact: true }).click(),
    ]);
    await assertStoredDifficulty(page, upload, name, '');
});
