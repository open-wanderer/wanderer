import { randomUUID } from 'node:crypto';
import { expect, test, type Page } from '../../fixtures';

test.beforeEach(async ({ context }) => {
    await context.route('**/styles/ofm.json', route => route.fulfill({ json: {
        version: 8, sources: {}, layers: [{ id: 'background', type: 'background', paint: { 'background-color': '#dae5df' } }],
    } }));
    await context.route('https://api.dicebear.com/**', route => route.fulfill({
        contentType: 'image/svg+xml',
        body: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"/>',
    }));
});

const difficultyField = (page: Page) => page.getByLabel('Difficulty', { exact: true });
const nameField = (page: Page) => page.locator('#trail-form input[name="name"]');

async function pickFile(page: Page, name: string) {
    const gpx = `<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
      <metadata><name>${name}</name></metadata><trk><trkseg>
        <trkpt lat="0" lon="-132.01"><ele>10</ele></trkpt>
        <trkpt lat="0" lon="-132.02"><ele>20</ele></trkpt>
      </trkseg></trk>
    </gpx>`;
    await page.locator('#fileInput').setInputFiles({
        name: `${name}.gpx`, mimeType: 'application/gpx+xml', buffer: Buffer.from(gpx),
    });
    await expect(nameField(page)).toHaveValue(name);
}

async function saveAndVerifyTrail(page: Page, name: string, difficulty: string, withFile: boolean) {
    const savedToast = page.getByRole('status').getByText('Trail saved successfully', { exact: true });
    await expect(savedToast).toHaveCount(0);
    const pending = page.waitForResponse(response =>
        new URL(response.url()).pathname === '/api/v1/trail/form'
        && response.request().method() === 'PUT',
    );
    await page.getByRole('button', { name: 'Save Trail', exact: true }).click();
    const saved = await pending;
    expect(saved.ok(), await saved.text()).toBeTruthy();
    const result = await saved.json();

    try {
        // The form response supplies the ID, but the editor still saves and reloads assets.
        await expect(savedToast).toBeVisible();
        const stored = await page.request.get(`/api/v1/trail/${result.id}`);
        await expect(stored).toBeOK();
        expect(await stored.json()).toMatchObject({ name, difficulty, gpx: withFile ? expect.stringMatching(/.+/) : '' });
    } finally {
        // Leave the editor before deleting the record and its preview.
        try {
            await page.goto('about:blank');
        } finally {
            await expect.soft(await page.request.delete(`/api/v1/trail/${result.id}`)).toBeOK();
        }
    }
}

test('a new trail saved without a file keeps the manual Easy default', async ({ page }) => {
    await page.goto('/trail/edit/new', { waitUntil: 'networkidle' });
    const name = `Manual trail ${randomUUID()}`;
    await expect(difficultyField(page)).toHaveValue('easy');
    await nameField(page).fill(name);
    await saveAndVerifyTrail(page, name, 'easy', false);
});

test('adding a GPX to a new trail drops the untouched Easy default', async ({ page }) => {
    await page.goto('/trail/edit/new', { waitUntil: 'networkidle' });
    const name = `Editor import ${randomUUID()}`;
    await expect(difficultyField(page)).toHaveValue('easy');
    await pickFile(page, name);
    await expect(difficultyField(page)).toHaveValue('');
    await saveAndVerifyTrail(page, name, '', true);
});

for (const explicitBlank of [false, true]) {
    const outcome = explicitBlank ? 'keeps an explicitly cleared grade' : 'restores the manual Easy default';
    test(`resetting and manually redrawing an imported route ${outcome}`, async ({ page }) => {
        await page.route('**/api/v1/valhalla/height', route => route.fulfill({ json: { height: [] } }));
        await page.goto('/trail/edit/new', { waitUntil: 'networkidle' });
        const difficulty = difficultyField(page);
        const name = `Manual redraw ${randomUUID()}`;
        await pickFile(page, name);
        await expect(difficulty).toHaveValue('');
        if (explicitBlank) {
            await difficulty.selectOption('moderate');
            await difficulty.selectOption('');
        }

        await page.getByRole('button', { name: 'Edit route', exact: true }).click();
        await page.getByRole('button', { name: 'Reset route', exact: true }).click();
        const distance = page.locator('#trail-form input[name="distance"]');
        const currentDistance = () => expect.poll(async () => Number(await distance.inputValue()));
        const expectedDifficulty = explicitBlank ? '' : 'easy';
        await currentDistance().toBe(0);
        await expect(difficulty).toHaveValue(expectedDifficulty);

        await page.getByRole('button', { name: 'undo route action' }).click();
        await currentDistance().toBeGreaterThan(0);
        await expect(difficulty).toHaveValue('');
        await page.getByRole('button', { name: 'redo route action' }).click();
        await currentDistance().toBe(0);
        await expect(difficulty).toHaveValue(expectedDifficulty);

        await page.getByRole('button', { name: 'edit route', exact: true }).click();
        await page.getByText('Enable auto-routing', { exact: true }).click();
        await expect(page.getByRole('checkbox', { name: 'Enable auto-routing' })).not.toBeChecked();
        await page.getByRole('button', { name: 'edit route', exact: true }).click();
        const canvas = page.locator('#trail-map .maplibregl-canvas');
        await canvas.click({ position: { x: 260, y: 220 } });
        await canvas.click({ position: { x: 380, y: 280 } });
        await currentDistance().toBeGreaterThan(0);

        await saveAndVerifyTrail(page, name, expectedDifficulty, true);
    });
}

test('adding and replacing files on a new trail preserves an explicitly chosen grade', async ({ page }) => {
    await page.goto('/trail/edit/new', { waitUntil: 'networkidle' });
    const difficulty = difficultyField(page);
    await difficulty.selectOption('difficult');
    await pickFile(page, `Graded import ${randomUUID()}`);
    await expect(difficulty).toHaveValue('difficult');

    const replacement = `Replacement import ${randomUUID()}`;
    await difficulty.selectOption('easy');
    await pickFile(page, replacement);
    await expect(difficulty).toHaveValue('easy');
    await saveAndVerifyTrail(page, replacement, 'easy', true);
});
