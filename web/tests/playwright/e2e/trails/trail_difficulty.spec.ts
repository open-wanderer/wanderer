import { randomUUID } from 'node:crypto';
import type { APIRequestContext, Locator } from '@playwright/test';
import type { SearchParams } from 'meilisearch';
import { expect, test, type Page } from '../../fixtures';
import { mockEmptyGeocoding } from '../search_helpers';

const track = Buffer.from(`<?xml version="1.0"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1"><trk><trkseg>
<trkpt lat="47.00" lon="8.00"><ele>500</ele><time>2024-05-01T10:00:00Z</time></trkpt>
<trkpt lat="47.01" lon="8.00"><ele>520</ele><time>2024-05-01T10:10:00Z</time></trkpt>
<trkpt lat="47.02" lon="8.00"><ele>525</ele><time>2024-05-01T10:20:00Z</time></trkpt>
</trkseg></trk></gpx>`);

async function expectNoDifficulty(record: Locator) {
    await expect(record).toBeVisible();
    await expect(record.locator('.fa-gauge')).toHaveCount(0);
    await expect(record.getByText('?', { exact: true })).toHaveCount(0);
}

async function openDifficulty(page: Page, chipLabel = 'Difficulty') {
    await page.locator('[data-search-root] input[type="search"]').first().click();
    await page.locator('.filter-chip').getByText(chipLabel, { exact: true }).click();
    const editor = page.locator('.difficulty-editor');
    await editor.getByRole('button', { name: 'Difficulty', exact: true }).click();
    return editor;
}

function waitForDifficultySearch(page: Page, clause?: string, cluster = false) {
    return page.waitForResponse(response => {
        if (new URL(response.url()).pathname !== `/api/v1/search/trails${cluster ? '/cluster' : ''}`) return false;
        const body = response.request().postDataJSON();
        const filter = cluster ? body?.filterText : body?.options?.filter;
        return typeof filter === 'string' && (clause ? filter.includes(` AND ${clause}`) : !filter.includes('difficulty'));
    });
}

async function searchHits(request: APIRequestContext, options: SearchParams, path = '/api/v1/search/trails', q = '') {
    const response = await request.post(path, { data: { q, options } });
    expect(response.ok(), await response.text()).toBeTruthy();
    return (await response.json()).hits as { id: string; name?: string; difficulty: 0 | 1 | 2 | null }[];
}

test('an unrated GPX trail stays unrated after editing and has its own search filter', async ({ page, context, playwright, baseURL }) => {
    test.setTimeout(90_000); // Leave time for asynchronous indexing and fixture cleanup.
    await mockEmptyGeocoding(context);
    await context.route('**/styles/ofm.json', route => route.fulfill({ json: {
        version: 8, sources: {}, layers: [{ id: 'background', type: 'background', paint: { 'background-color': '#dae5df' } }],
    } }));
    await context.route('https://api.dicebear.com/**', route => route.fulfill({
        contentType: 'image/svg+xml',
        body: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"/>',
    }));

    const profile = await page.request.get('/api/v1/profile/@Test');
    expect(profile.ok(), await profile.text()).toBeTruthy();
    const { actor } = await profile.json();
    const suffix = randomUUID();
    const fixtureName = (label: string) => `Difficulty regression ${label} ${suffix}`;
    const createdTrailIds: string[] = [];

    // Use the real multipart API to store the GPX and an unset difficulty,
    // the same persisted state as a provider import without a rating.
    async function addTrail(name: string, difficulty?: string, isPublic = true) {
        const response = await page.request.put('/api/v1/trail/form', { multipart: {
            name, author: actor.id, public: String(isPublic), lat: '47', lon: '8',
            ...(difficulty ? { difficulty } : {}),
            gpx: { name: 'ridge.gpx', mimeType: 'application/gpx+xml', buffer: track },
        } });
        expect(response.ok(), await response.text()).toBeTruthy();
        const trail: { id: string; name: string; difficulty: string } = await response.json();
        createdTrailIds.push(trail.id);
        return trail;
    }

    try {
        const unrated = await addTrail(fixtureName('unrated'));
        expect(unrated.difficulty).toBe('');
        const easy = await addTrail(fixtureName('graded'), 'easy');
        const moderate = await addTrail(fixtureName('moderate'), 'moderate');
        const difficult = await addTrail(fixtureName('difficult'), 'difficult');
        const fixtureFilter = `id IN [${createdTrailIds.map(id => `'${id}'`).join(',')}]`;
        const updatedName = fixtureName('edited');
        await page.goto(`/trail/edit/${unrated.id}`, { waitUntil: 'networkidle' });
        await page.locator('#trail-form input[name="name"]').fill(updatedName);
        const saved = page.waitForResponse(response =>
            new URL(response.url()).pathname === `/api/v1/trail/form/${unrated.id}`
            && response.request().method() === 'POST',
        );
        await page.getByRole('button', { name: 'Save Trail' }).click();
        expect((await saved).status()).toBe(200);
        const stored = await (await page.request.get(`/api/v1/trail/${unrated.id}`)).json();
        expect(stored).toMatchObject({ name: updatedName, difficulty: '' });

        const easyHit = { id: easy.id, name: easy.name, difficulty: 0 };
        const moderateHit = { id: moderate.id, name: moderate.name, difficulty: 1 };
        const difficultHit = { id: difficult.id, name: difficult.name, difficulty: 2 };
        const unratedHit = { id: unrated.id, name: updatedName, difficulty: null };
        const ascending = [easyHit, moderateHit, difficultHit, unratedHit];
        const descending = [difficultHit, moderateHit, easyHit, unratedHit];
        // Wait for the edit's index update, not just the original document.
        await expect.poll(() => searchHits(page.request, {
            filter: fixtureFilter, sort: ['difficulty:asc'], attributesToRetrieve: ['id', 'name', 'difficulty'],
        }), { timeout: 20_000 }).toEqual(ascending);

        for (const [direction, expected] of [['asc', ascending], ['desc', descending]] as const) {
            const options = { filter: fixtureFilter, sort: [`difficulty:${direction}`] };
            const hits = await searchHits(page.request, options);
            expect(hits).toMatchObject(expected);
            for (const hit of hits) expect(hit).not.toHaveProperty('difficulty_grade');
            // Equal-relevance matches on a profile use the same difficulty sort
            // without requiring a special projection.
            expect(await searchHits(page.request, options, '/api/v1/profile/@Test/trails', 'Difficulty regression'))
                .toMatchObject(expected);
        }
        const [bestMatch] = await searchHits(page.request, {
            filter: fixtureFilter, sort: ['difficulty:asc'],
        }, '/api/v1/search/trails', 'Difficulty regression edited');
        expect(bestMatch).toMatchObject(unratedHit);

        await page.goto(`/trail/view/@Test/${unrated.id}`);
        const info = page.locator('.trail-info-panel-header');
        await expect(info.getByRole('heading', { name: updatedName, exact: true })).toBeVisible();
        await expectNoDifficulty(info);
        await page.goto(`/trail/view/@Test/${easy.id}`);
        await expect(info.locator('h3').filter({ has: page.locator('.fa-gauge') })).toHaveText('Easy');

        await page.goto('/lists/edit/new');
        await expect(page.locator('#trail-map canvas.maplibregl-canvas')).toBeAttached();
        const listSearch = page.getByPlaceholder('Search trails...');
        const listSearchResponse = (q: string) => page.waitForResponse(response =>
            new URL(response.url()).pathname === '/api/v1/search/trails'
            && response.request().method() === 'POST'
            && response.request().postDataJSON()?.q === q,
        );
        async function addToList(name: string) {
            const searched = listSearchResponse(name);
            await listSearch.fill(name);
            expect((await searched).ok()).toBeTruthy();
            // Wait for this query's top hit, not an item in the preceding menu.
            const reset = listSearchResponse('');
            await page.locator('.menu-item').first().getByText(name, { exact: true }).click();
            await (await reset).finished();
            return page.getByRole('heading', { name, exact: true }).locator('..');
        }
        await expectNoDifficulty(await addToList(updatedName));
        const selectedEasy = await addToList(easy.name);
        await expect(selectedEasy.locator('span').filter({ has: page.locator('.fa-gauge') })).toHaveText('Easy');

        // A legacy permutation with named grades is still the unfiltered default.
        await page.evaluate(author => localStorage.setItem('trailListFilter', JSON.stringify({
            author, difficulty: [2, 'easy', 'moderate'],
        })), actor.id);
        await page.goto('/trails');
        const results = page.locator('#trails');
        const card = results.locator('.trail-card').filter({ hasText: updatedName });
        await expectNoDifficulty(card);
        await expect(results.locator('.trail-card').filter({ hasText: easy.name })
            .locator('p').filter({ has: page.locator('.fa-gauge') })).toHaveText('Easy');
        const view = page.locator('.search-toolbar .control-button[aria-controls$="-view"]');
        await view.click();
        await page.locator('.view-menu input[value="list"]').check();
        await page.keyboard.press('Escape');
        const item = results.locator('li').filter({ has: page.getByRole('heading', { name: updatedName, exact: true }) });
        await expectNoDifficulty(item);
        await expect(results.locator('li').filter({ has: page.getByRole('heading', { name: easy.name, exact: true }) })
            .locator('p').filter({ has: page.locator('.fa-gauge') })).toHaveText('Easy');
        await view.click();
        await page.locator('.view-menu input[value="table"]').check();
        await page.keyboard.press('Escape');
        const row = (name: string) => results.getByRole('row').filter({ hasText: name });
        const difficultyHeader = results.getByRole('columnheader', { name: 'Difficulty', exact: true });
        await expect(difficultyHeader).toBeVisible();
        const difficultyColumn = await difficultyHeader.evaluate((cell: HTMLTableCellElement) => cell.cellIndex);
        await expect(row(updatedName).getByRole('cell').nth(difficultyColumn)).toHaveText('');
        await expect(row(easy.name).getByRole('cell').nth(difficultyColumn)).toHaveText('Easy');
        await expect(row(moderate.name).getByRole('cell').nth(difficultyColumn)).toHaveText('Moderate');

        const difficultyChip = page.locator('.applied-chip[data-filter-key="difficulty"]');
        const closePicker = () => page.getByRole('button', { name: 'Close search', exact: true }).click();
        const listReady = () => expect(page.locator('.result-content')).toHaveAttribute('aria-busy', 'false');
        let dropdown = await openDifficulty(page);
        const easySearch = waitForDifficultySearch(page, 'difficulty IN [0]');
        await dropdown.getByRole('button', { name: 'Easy', exact: true }).click();
        await closePicker();
        expect((await easySearch).ok()).toBeTruthy();
        await listReady();
        await expect(row(easy.name)).toBeVisible();
        await expect(row(updatedName)).toHaveCount(0);

        dropdown = await openDifficulty(page, 'Easy');
        const allRatedSearch = waitForDifficultySearch(page, 'difficulty IN [0,1,2]');
        await dropdown.getByRole('button', { name: 'Moderate', exact: true }).click();
        await dropdown.getByRole('button', { name: 'Difficult', exact: true }).click();
        await closePicker();
        expect((await allRatedSearch).ok()).toBeTruthy();
        await listReady();
        await expect(difficultyChip).toHaveText('Easy, Moderate, Difficult');
        await expect(row(moderate.name)).toBeVisible();
        await expect(row(updatedName)).toHaveCount(0);

        await difficultyChip.click();
        await expect(row(updatedName)).toBeVisible();
        await expect(difficultyChip).toHaveCount(0);

        dropdown = await openDifficulty(page);
        const unratedClause = 'difficulty IS NULL';
        const unratedSearch = waitForDifficultySearch(page, unratedClause);
        await dropdown.getByRole('button', { name: 'Not specified', exact: true }).click();
        await expect(dropdown.getByRole('button', { name: 'Difficulty', exact: true })).toHaveText('Not specified');
        await closePicker();
        expect((await unratedSearch).ok()).toBeTruthy();
        await listReady();
        await expect(difficultyChip).toHaveText('Not specified');
        await expect(row(updatedName)).toBeVisible();
        await expect(row(easy.name)).toHaveCount(0);
        await expect(row(moderate.name)).toHaveCount(0);

        const restoredSearch = waitForDifficultySearch(page, unratedClause);
        await page.reload();
        expect((await restoredSearch).ok()).toBeTruthy();
        await listReady();
        await expect(row(updatedName)).toBeVisible();
        await expect(row(easy.name)).toHaveCount(0);

        dropdown = await openDifficulty(page, 'Not specified');
        await expect(dropdown.getByRole('button', { name: 'Not specified', exact: true })).toHaveAttribute('aria-pressed', 'true');
        const mixedClause = '(difficulty IN [0] OR difficulty IS NULL)';
        const mixedSearch = waitForDifficultySearch(page, mixedClause);
        await dropdown.getByRole('button', { name: 'Easy', exact: true }).click();
        await closePicker();
        expect((await mixedSearch).ok()).toBeTruthy();
        await listReady();
        await expect(difficultyChip).toHaveText('Easy, Not specified');
        await expect(row(updatedName)).toBeVisible();
        await expect(row(easy.name)).toBeVisible();
        await expect(row(moderate.name)).toHaveCount(0);

        const mixedMarkers = waitForDifficultySearch(page, mixedClause, true);
        await page.getByRole('button', { name: 'Show on map', exact: true }).click();
        expect((await mixedMarkers).ok()).toBeTruthy();
        const mapResults = page.locator('.trail-results');
        await expect(mapResults.getByRole('heading', { name: easy.name, exact: true })).toBeVisible();
        await expect(mapResults.getByRole('heading', { name: updatedName, exact: true })).toBeVisible();

        dropdown = await openDifficulty(page, 'Easy, Not specified');
        const unratedMarkers = waitForDifficultySearch(page, unratedClause, true);
        await dropdown.getByRole('button', { name: 'Easy', exact: true }).click();
        await closePicker();
        expect((await unratedMarkers).ok()).toBeTruthy();
        await expect(difficultyChip).toHaveText('Not specified');
        await expect(mapResults.getByRole('heading', { name: easy.name, exact: true })).toHaveCount(0);
        await expect(mapResults.getByRole('heading', { name: updatedName, exact: true })).toBeVisible();

        await page.getByRole('searchbox', { name: 'Search trails', exact: true }).fill(suffix);
        const suggestions = page.locator('[data-kind="trails"]');
        await expect(suggestions.getByText(updatedName, { exact: true })).toBeVisible();
        await expect(suggestions.getByText(easy.name, { exact: true })).toHaveCount(0);

        await page.goBack();
        await expect(page).toHaveURL('/trails');
        await expect(difficultyChip).toHaveText('Easy, Not specified');

        dropdown = await openDifficulty(page, 'Easy, Not specified');
        const allOptionsSearch = waitForDifficultySearch(page);
        await dropdown.getByRole('button', { name: 'Moderate', exact: true }).click();
        await dropdown.getByRole('button', { name: 'Difficult', exact: true }).click();
        await closePicker();
        expect((await allOptionsSearch).ok()).toBeTruthy();
        await listReady();
        await expect(difficultyChip).toHaveCount(0);
        await expect(row(updatedName)).toBeVisible();
        await expect(row(easy.name)).toBeVisible();
        await expect(row(moderate.name)).toBeVisible();

        const resetSearch = waitForDifficultySearch(page);
        await page.getByRole('button', { name: 'Clear all', exact: true }).click();
        expect((await resetSearch).ok()).toBeTruthy();
        await listReady();
        const savedFilter = await page.evaluate(() => JSON.parse(localStorage.getItem('trailListFilter')!));
        expect(savedFilter).not.toHaveProperty('includeUnrated');

        // An explicit empty form value must clear an indexed rating, without
        // exposing the now-unrated private trail to an anonymous search.
        const privateTrail = await addTrail(fixtureName('private'), 'difficult', false);
        const privateFilter = `id = '${privateTrail.id}'`;
        const attributesToRetrieve = ['id', 'difficulty'];
        await expect.poll(() => searchHits(page.request, { filter: privateFilter, attributesToRetrieve }), {
            timeout: 20_000,
        }).toEqual([{ id: privateTrail.id, difficulty: 2 }]);
        const cleared = await page.request.post(`/api/v1/trail/form/${privateTrail.id}`, { multipart: { difficulty: '' } });
        expect(cleared.ok(), await cleared.text()).toBeTruthy();
        expect(await cleared.json()).toMatchObject({ difficulty: '', public: false });
        const mixed = {
            filter: `(${fixtureFilter} OR ${privateFilter}) AND ${mixedClause}`,
            attributesToRetrieve,
            sort: ['difficulty:asc'],
        };
        const visibleHits = [{ id: easy.id, difficulty: 0 }, { id: unrated.id, difficulty: null }];
        await expect.poll(() => searchHits(page.request, mixed), { timeout: 20_000 }).toEqual(expect.arrayContaining([
            ...visibleHits, { id: privateTrail.id, difficulty: null },
        ]));
        const visitor = await playwright.request.newContext({ baseURL, storageState: { cookies: [], origins: [] } });
        try {
            expect(await searchHits(visitor, mixed)).toEqual(visibleHits);
        } finally {
            await visitor.dispose();
        }
    } finally {
        for (const id of createdTrailIds) {
            try {
                const deleted = await page.request.delete(`/api/v1/trail/${id}`);
                expect.soft(deleted.ok(), `Delete trail ${id}: ${await deleted.text()}`).toBeTruthy();
            } catch (error) {
                expect.soft(error, `Delete trail ${id}`).toBeUndefined();
            }
        }
    }
});
