import { randomUUID } from 'node:crypto';
import type { Locator } from '@playwright/test';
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
        return typeof filter === 'string' && (clause ? filter.includes(` AND ${clause}`) : !filter.includes('difficulty_grade'));
    });
}

test('an unrated GPX trail stays unrated after editing and has its own search filter', async ({ page, context }) => {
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
    async function addTrail(name: string, difficulty?: string) {
        const response = await page.request.put('/api/v1/trail/form', { multipart: {
            name, author: actor.id, public: 'true', lat: '47', lon: '8',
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
        const fixtureFilter = `id IN ['${unrated.id}','${easy.id}']`;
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

        // Wait for the edit's index update, not just the original document.
        // Both hits must still match the legacy numeric Easy filter.
        await expect.poll(async () => {
            const response = await page.request.post('/api/v1/search/trails', { data: {
                q: '',
                options: {
                    filter: `${fixtureFilter} AND difficulty IN [0]`,
                    sort: ['difficulty:asc'],
                    attributesToRetrieve: ['id', 'name', 'difficulty', 'difficulty_grade'],
                },
            } });
            expect(response.ok(), await response.text()).toBeTruthy();
            return (await response.json()).hits;
        }, { timeout: 20_000 }).toEqual(expect.arrayContaining([
            { id: unrated.id, name: updatedName, difficulty: 0, difficulty_grade: null },
            { id: easy.id, name: easy.name, difficulty: 0, difficulty_grade: 0 },
        ]));

        // Profile requests keep the peer-compatible sort name, but an explicit
        // grade projection lets the local origin sort rated trails first.
        const sorted = await page.request.post('/api/v1/profile/@Test/trails', { data: {
            q: '',
            options: {
                filter: fixtureFilter,
                attributesToRetrieve: ['id', 'difficulty', 'difficulty_grade'],
                sort: ['difficulty:asc', 'name:asc'],
            },
        } });
        expect(sorted.ok(), await sorted.text()).toBeTruthy();
        expect((await sorted.json()).hits).toEqual([
            { id: easy.id, difficulty: 0, difficulty_grade: 0 },
            { id: unrated.id, difficulty: 0, difficulty_grade: null },
        ]);

        await page.goto(`/trail/view/@Test/${unrated.id}`);
        const info = page.locator('.trail-info-panel-header');
        await expect(info.getByRole('heading', { name: updatedName, exact: true })).toBeVisible();
        await expectNoDifficulty(info);
        await page.goto(`/trail/view/@Test/${easy.id}`);
        await expect(info.locator('h3').filter({ has: page.locator('.fa-gauge') })).toHaveText('Easy');

        await page.goto('/lists/edit/new');
        const listSearch = page.getByPlaceholder('Search trails...');
        async function addToList(name: string) {
            await listSearch.fill(name);
            await page.locator('.menu-item').getByText(name, { exact: true }).click();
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
        const easySearch = waitForDifficultySearch(page, 'difficulty_grade IN [0]');
        await dropdown.getByRole('button', { name: 'Easy', exact: true }).click();
        await closePicker();
        expect((await easySearch).ok()).toBeTruthy();
        await listReady();
        await expect(row(easy.name)).toBeVisible();
        await expect(row(updatedName)).toHaveCount(0);

        dropdown = await openDifficulty(page, 'Easy');
        const allRatedSearch = waitForDifficultySearch(page, 'difficulty_grade IN [0,1,2]');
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
        const unratedClause = 'difficulty_grade IS NULL';
        const unratedSearch = waitForDifficultySearch(page, unratedClause);
        await dropdown.getByRole('button', { name: 'No difficulty', exact: true }).click();
        await expect(dropdown.getByRole('button', { name: 'Difficulty', exact: true })).toHaveText('No difficulty');
        await closePicker();
        expect((await unratedSearch).ok()).toBeTruthy();
        await listReady();
        await expect(difficultyChip).toHaveText('No difficulty');
        await expect(row(updatedName)).toBeVisible();
        await expect(row(easy.name)).toHaveCount(0);
        await expect(row(moderate.name)).toHaveCount(0);

        const restoredSearch = waitForDifficultySearch(page, unratedClause);
        await page.reload();
        expect((await restoredSearch).ok()).toBeTruthy();
        await listReady();
        await expect(row(updatedName)).toBeVisible();
        await expect(row(easy.name)).toHaveCount(0);

        dropdown = await openDifficulty(page, 'No difficulty');
        await expect(dropdown.getByRole('button', { name: 'No difficulty', exact: true })).toHaveAttribute('aria-pressed', 'true');
        const mixedClause = '(difficulty_grade IN [0] OR difficulty_grade IS NULL)';
        const mixedSearch = waitForDifficultySearch(page, mixedClause);
        await dropdown.getByRole('button', { name: 'Easy', exact: true }).click();
        await closePicker();
        expect((await mixedSearch).ok()).toBeTruthy();
        await listReady();
        await expect(difficultyChip).toHaveText('Easy, No difficulty');
        await expect(row(updatedName)).toBeVisible();
        await expect(row(easy.name)).toBeVisible();
        await expect(row(moderate.name)).toHaveCount(0);

        const mixedMarkers = waitForDifficultySearch(page, mixedClause, true);
        await page.getByRole('button', { name: 'Show on map', exact: true }).click();
        expect((await mixedMarkers).ok()).toBeTruthy();
        const mapResults = page.locator('.trail-results');
        await expect(mapResults.getByRole('heading', { name: easy.name, exact: true })).toBeVisible();
        await expect(mapResults.getByRole('heading', { name: updatedName, exact: true })).toBeVisible();

        dropdown = await openDifficulty(page, 'Easy, No difficulty');
        const unratedMarkers = waitForDifficultySearch(page, unratedClause, true);
        await dropdown.getByRole('button', { name: 'Easy', exact: true }).click();
        await closePicker();
        expect((await unratedMarkers).ok()).toBeTruthy();
        await expect(difficultyChip).toHaveText('No difficulty');
        await expect(mapResults.getByRole('heading', { name: easy.name, exact: true })).toHaveCount(0);
        await expect(mapResults.getByRole('heading', { name: updatedName, exact: true })).toBeVisible();

        await page.getByRole('searchbox', { name: 'Search trails', exact: true }).fill(suffix);
        const suggestions = page.locator('[data-kind="trails"]');
        await expect(suggestions.getByText(updatedName, { exact: true })).toBeVisible();
        await expect(suggestions.getByText(easy.name, { exact: true })).toHaveCount(0);

        await page.goBack();
        await expect(page).toHaveURL('/trails');
        await expect(difficultyChip).toHaveText('Easy, No difficulty');

        dropdown = await openDifficulty(page, 'Easy, No difficulty');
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
