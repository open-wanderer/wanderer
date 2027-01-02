import { expect, test } from '../../fixtures';

test('focuses one editor track on demand and keeps the zoom when reordering', async ({ page }) => {
    test.setTimeout(60_000);
    await page.setViewportSize({ width: 1440, height: 950 });
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await page.route('**/styles/ofm.json', route => route.fulfill({
        json: { version: 8, sources: {}, layers: [{ id: 'background', type: 'background' }] },
    }));
    const profile = await page.request.get('/api/v1/profile/@Test');
    const { actor } = await profile.json();
    const ids: string[] = [];
    let listId: string | undefined;
    try {
        // The middle route crosses the canvas centre after fitting all three.
        for (const lat of [47, 47.01, 47.02]) {
            const points = [8, 8.005, 8.01].map((lon, i) =>
                `<trkpt lat="${lat}" lon="${lon}"><ele>${500 + i * 10}</ele></trkpt>`).join('');
            const buffer = Buffer.from(`<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
                <trk><trkseg>${points}</trkseg></trk></gpx>`);
            const created = await page.request.put('/api/v1/trail/form', { multipart: {
                name: `Editor route ${lat}`, author: actor.id, public: 'false', lat: String(lat), lon: '8',
                gpx: { name: 'route.gpx', mimeType: 'application/gpx+xml', buffer },
            } });
            expect(created.ok(), await created.text()).toBeTruthy();
            ids.push((await created.json()).id);
        }
        const list = await page.request.put('/api/v1/list', {
            data: { name: 'Editor map', author: actor.id, public: false, trails: ids },
        });
        expect(list.ok(), await list.text()).toBeTruthy();
        listId = (await list.json()).id;
        const tracks: string[] = [];
        page.on('request', request => {
            const path = new URL(request.url()).pathname;
            if (path.endsWith('/track')) tracks.push(path);
        });
        await page.goto(`/lists/edit/${listId}`, { waitUntil: 'networkidle' });
        const chart = page.locator('#elevation-profile-chart');
        const scale = page.locator('#trail-map .maplibregl-ctrl-scale');
        await expect(scale).toHaveText(/^\d+\s*m$/);
        await expect(chart).toBeHidden();
        expect(tracks).toEqual([]);
        await page.locator('#trail-map canvas.maplibregl-canvas').click();
        await expect(chart).toBeVisible();
        const selected = page.locator('#list-form .bg-secondary-hover');
        await expect(selected).toContainText('Editor route 47.01');
        await expect(scale).toHaveText(/^\d{1,2}\s*m$/);
        const focused = await scale.innerText();
        await page.getByRole('button', { name: 'Zoom in', exact: true }).click();
        await expect(scale).not.toHaveText(focused);
        const zoomed = await scale.innerText();
        await selected.getByRole('button', { name: 'Move down' }).click();
        await expect(page.getByRole('heading', { name: 'Editor route 47.01' })).toBeVisible();
        await expect(selected.getByRole('button', { name: 'Move down' })).toHaveCount(0);
        await expect(chart).toBeVisible();
        await expect(scale).toHaveText(zoomed);
        await selected.getByRole('button', { name: 'Remove trail' }).click();
        await expect(chart).toBeHidden();
        await expect(selected).toHaveCount(0);
        expect(tracks).toEqual([`/api/v1/trail/${ids[1]}/track`]);
    } finally {
        if (listId) await page.request.delete(`/api/v1/list/${listId}`);
        for (const id of ids) await page.request.delete(`/api/v1/trail/${id}`);
    }
});
