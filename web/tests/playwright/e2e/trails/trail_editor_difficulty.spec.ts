import { randomUUID } from 'node:crypto';
import { expect, test, type Page } from '../../fixtures';

const difficultyField = (page: Page) => page.locator('#trail-form select[name="difficulty"]');

// Keep the editor and trail API real without relying on external tiles or avatars.
test.beforeEach(async ({ context }) => {
    await context.route('**/styles/ofm.json', route => route.fulfill({ json: {
        version: 8, sources: {}, layers: [{ id: 'background', type: 'background', paint: { 'background-color': '#dae5df' } }],
    } }));
    await context.route('https://api.dicebear.com/**', route => route.fulfill({
        contentType: 'image/svg+xml',
        body: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"/>',
    }));
});

async function saveAndReadTrail(page: Page, id: string) {
    const saved = page.waitForResponse(response =>
        new URL(response.url()).pathname === `/api/v1/trail/form/${id}`
        && response.request().method() === 'POST',
    );
    const save = page.getByRole('button', { name: 'Save Trail', exact: true });
    await save.click();
    expect((await saved).status()).toBe(200);
    await expect(save).toBeEnabled();

    const stored = await page.request.get(`/api/v1/trail/${id}`);
    await expect(stored).toBeOK();
    return stored.json();
}

test('the editor retains a stored grade and can clear and restore it', async ({ page }) => {
    const profile = await page.request.get('/api/v1/profile/@Test');
    await expect(profile).toBeOK();
    const { actor } = await profile.json();
    const name = `Difficulty editor ${randomUUID()}`;
    const created = await page.request.put('/api/v1/trail/form', {
        multipart: { name, author: actor.id, difficulty: 'moderate' },
    });
    await expect(created).toBeOK();
    const { id } = await created.json();

    try {
        await page.goto(`/trail/edit/${id}`, { waitUntil: 'networkidle' });
        const difficulty = difficultyField(page);
        await expect(difficulty).toHaveValue('moderate');
        const blank = difficulty.locator('option').first();
        await expect(blank).toHaveAttribute('value', '');
        await expect(blank).toHaveJSProperty('textContent', '');
        await expect(blank).toHaveJSProperty('label', '');
        await expect(blank).toBeEnabled();
        await expect(blank).toHaveAccessibleName('No difficulty');
        await expect(difficulty).toHaveAccessibleName('Difficulty');

        const editedName = `${name} edited`;
        await page.locator('#trail-form input[name="name"]').fill(editedName);
        expect(await saveAndReadTrail(page, id)).toMatchObject({ name: editedName, difficulty: 'moderate' });
        await expect(difficulty).toHaveValue('moderate');

        await difficulty.selectOption('');
        expect(await saveAndReadTrail(page, id)).toMatchObject({ name: editedName, difficulty: '' });
        await expect(difficulty).toHaveValue('');

        await page.reload({ waitUntil: 'networkidle' });
        await expect(blank).toHaveJSProperty('selected', true);

        await difficulty.selectOption('difficult');
        expect(await saveAndReadTrail(page, id)).toMatchObject({ name: editedName, difficulty: 'difficult' });
        await page.reload({ waitUntil: 'networkidle' });
        await expect(difficulty).toHaveValue('difficult');
    } finally {
        const deleted = await page.request.delete(`/api/v1/trail/${id}`);
        await expect.soft(deleted).toBeOK();
    }
});

test('a new trail still starts with Easy selected', async ({ page }) => {
    await page.goto('/trail/edit/new', { waitUntil: 'networkidle' });
    await expect(difficultyField(page)).toHaveValue('easy');
});
