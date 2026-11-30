import { randomInt, randomUUID } from 'node:crypto';
import { expect, test } from '../../fixtures';

test('Create → From file uploads a GPX directly and stores no difficulty', async ({ page, context }) => {
    test.setTimeout(60_000); // Allow the optional elevation lookup to time out.
    await context.route('https://api.dicebear.com/**', route => route.fulfill({
        contentType: 'image/svg+xml',
        body: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"/>',
    }));

    await page.goto('/settings/profile', { waitUntil: 'networkidle' });
    const navbar = page.locator('.app-navbar');
    await navbar.getByRole('button', { name: 'Create', exact: true }).click();
    await navbar.getByRole('link', { name: 'From file', exact: true }).click();
    await expect(page).toHaveURL('/settings/export');

    const name = `File import ${randomUUID()}`;
    // An equatorial start skips reverse geocoding. Vary position and distance
    // to avoid duplicate matches across runs, even if an old index entry remains.
    const start = randomInt(-165_000_000, -110_000_000) / 1_000_000;
    const end = start + randomInt(1_500, 100_000) / 1_000_000;
    const gpx = `<?xml version="1.0"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
  <metadata><name>${name}</name></metadata>
  <trk><trkseg>
    <trkpt lat="0" lon="${start.toFixed(6)}"><ele>10</ele><time>2024-05-01T10:00:00Z</time></trkpt>
    <trkpt lat="0" lon="${end.toFixed(6)}"><ele>12</ele><time>2024-05-01T10:10:00Z</time></trkpt>
  </trkseg></trk>
</gpx>`;

    const [upload] = await Promise.all([
        page.waitForResponse(response => new URL(response.url()).pathname === '/api/v1/trail/upload'
            && response.request().method() === 'PUT', { timeout: 45_000 }),
        page.locator('#file-input').setInputFiles({
            name: `${name}.gpx`, mimeType: 'application/gpx+xml', buffer: Buffer.from(gpx),
        }),
    ]);
    expect(upload.ok(), await upload.text()).toBeTruthy();
    const { id } = await upload.json();

    try {
        const stored = await page.request.get(`/api/v1/trail/${id}`);
        expect(stored.ok(), await stored.text()).toBeTruthy();
        expect(await stored.json()).toMatchObject({ name, difficulty: '' });
        await expect(page).toHaveURL('/settings/export');
    } finally {
        const deleted = await page.request.delete(`/api/v1/trail/${id}`);
        expect.soft(deleted.ok(), `Delete trail ${id}: ${await deleted.text()}`).toBeTruthy();
    }
});
