import { expect, test } from '../../fixtures';
import { expectActiveNavigation } from '../navigation_helpers';
import { IndexPage } from '../../pages/index_page';

test('index page does not show error', async ({ page }) => {
	const indexPage = new IndexPage(page);
	await indexPage.goto()
	await expectActiveNavigation(page, "/");
	await indexPage.hasNoError()
});

test('location search works', async ({ page, context }) => {
    const munich = { lat: 48.1374, lon: 11.5755 };
    await context.route(url => url.pathname === '/api/v1/geocoding/search' &&
        url.searchParams.get('q') === 'Munich', route => route.fulfill({ json: {
        type: 'FeatureCollection',
        features: [{
            type: 'Feature',
            geometry: { type: 'Point', coordinates: [munich.lon, munich.lat] },
            properties: {
                name: 'Munich', display_name: 'Munich, Bavaria, Germany',
                category: 'boundary', type: 'administrative', addresstype: 'city',
                address: { city: 'Munich', state: 'Bavaria', country: 'Germany', country_code: 'de' },
            },
        }],
    } }));

    const indexPage = new IndexPage(page);
    await indexPage.goto();
    await expectActiveNavigation(page, '/');
    await page.locator('input[name="q"]').fill('Munich');

    const suggestion = page.locator('.menu-item').filter({
        has: page.getByText('Munich, Bavaria, Germany', { exact: true }),
    });
    await expect(suggestion.getByText('Munich', { exact: true })).toBeVisible();
    // The map replaces the initial center parameters with bounds after loading.
    await Promise.all([
        page.waitForURL(url => url.pathname === '/map' &&
            Number(url.searchParams.get('lat')) === munich.lat &&
            Number(url.searchParams.get('lon')) === munich.lon, { waitUntil: 'commit' }),
        suggestion.click(),
    ]);
    await expect(page.locator('.map-results .maplibregl-canvas')).toBeVisible();
});


test('remeasures the active link after navigation text changes size', async ({ page }) => {
    await page.goto('/');
    await page.evaluate(() => document.fonts.ready);
    await expectActiveNavigation(page, '/');
    await page.locator('#nav-bar-links a').evaluateAll(links => {
        for (const link of links) (link as HTMLElement).style.fontSize = '24px';
    });
    await expectActiveNavigation(page, '/');
});
