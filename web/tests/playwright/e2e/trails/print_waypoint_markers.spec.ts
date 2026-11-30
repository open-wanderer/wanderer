import { expect, test } from '../../fixtures';

test('shows the linked waypoint on both maps and only on the interactive profile', async ({ page, context }) => {
    await context.route('**/styles/ofm.json', route => route.fulfill({ json: {
        version: 8,
        sources: {},
        glyphs: `${new URL(route.request().url()).origin}/test-glyphs/{fontstack}/{range}.pbf`,
        layers: [{ id: 'background', type: 'background', paint: { 'background-color': '#dae5df' } }],
    } }));
    await context.route('**/test-glyphs/**', route => route.fulfill({ body: '' }));
    await context.route('https://api.dicebear.com/**', route => route.fulfill({
        contentType: 'image/svg+xml', body: '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"/>',
    }));

    const profile = await page.request.get('/api/v1/profile/@Test');
    expect(profile.ok(), await profile.text()).toBeTruthy();
    const { actor } = await profile.json();
    const track = [500, 540, 620, 580, 530].map((elevation, i) =>
        `<trkpt lat="${47 + i * 0.002}" lon="${11 + i * 0.003}"><ele>${elevation}</ele></trkpt>`
    ).join('');
    const created = await page.request.put('/api/v1/trail/form', { multipart: {
        author: actor.id,
        name: 'Print waypoint fixture',
        lat: '47',
        lon: '11',
        gpx: { name: 'track.gpx', mimeType: 'application/gpx+xml', buffer: Buffer.from(
            `<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>${track}</trkseg></trk></gpx>`
        ) },
    } });
    expect(created.ok(), await created.text()).toBeTruthy();
    const { id } = await created.json();

    try {
        const name = 'Fixture viewpoint';
        const waypoint = await page.request.put('/api/v1/waypoint', { data: {
            author: actor.id, trail: id, name, lat: 47.004, lon: 11.006, icon: 'binoculars',
        } });
        expect(waypoint.ok(), await waypoint.text()).toBeTruthy();
        const { id: waypointId } = await waypoint.json();
        const mapMarker = `.maplibregl-marker[id="${waypointId}"]`;
        const trailPath = `/map/trail/@Test/${id}`;

        await page.goto(trailPath);
        await expect(page.locator(`.wp-marker .tooltip[data-title="${name}"]`)).toBeVisible();
        await expect(page.locator(mapMarker)).toBeVisible();

        await page.goto(`${trailPath}/print`);
        const profile = page.locator('#elevation-profile svg#print-elevation-svg');
        await expect(profile).toBeVisible();
        await expect(profile.locator('.profile-axis text').first()).toBeVisible();
        await expect(page.locator(`#paper ${mapMarker}`)).toBeVisible();
        // The ruler appears when the loaded trail is fitted, after profile data is set.
        await expect(page.locator('#ruler text').first()).toBeVisible();
        await expect(page.locator('#paper #elevation-profile-chart, #paper .wp-marker, #paper #waypoint-container')).toHaveCount(0);
    } finally {
        const deleted = await page.request.delete(`/api/v1/trail/${id}`);
        expect.soft(deleted.ok(), await deleted.text()).toBeTruthy();
    }
});
