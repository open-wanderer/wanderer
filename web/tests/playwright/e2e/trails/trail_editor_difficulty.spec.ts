import { randomUUID } from 'node:crypto';
import en from '../../../../src/lib/i18n/locales/en.json' with { type: 'json' };
import { expect, test, type Page } from '../../fixtures';

const difficultyField = (page: Page) =>
    page.locator('#trail-form').getByRole('combobox', { name: en.difficulty, exact: true });

test.use({ locale: 'en-US' });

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

async function saveAndExpectTrail(page: Page, id: string, expected: { name: string; difficulty: string }) {
    const saved = page.waitForResponse(response =>
        new URL(response.url()).pathname === `/api/v1/trail/form/${id}`
        && response.request().method() === 'POST',
    );
    const save = page.getByRole('button', { name: en['save-trail'], exact: true });
    await save.click();
    const response = await saved;
    expect(response.status()).toBe(200);
    const request = response.request();
    const multipart = await new Response(request.postData(), {
        headers: { 'content-type': request.headers()['content-type'] },
    }).formData();
    expect(multipart.get('difficulty')).toBe(expected.difficulty);
    await expect(save).toBeEnabled();

    const stored = await page.request.get(`/api/v1/trail/${id}`);
    await expect(stored).toBeOK();
    expect(await stored.json()).toMatchObject(expected);
}

test('the editor retains a stored grade and can change, clear and restore it', async ({ page }) => {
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
        const unrated = difficulty.locator('option').first();
        await expect(unrated).toHaveAttribute('value', '');
        await expect(unrated).toHaveJSProperty('label', en['no-difficulty']);
        await expect(unrated).toBeEnabled();

        const editedName = `${name} edited`;
        await page.locator('#trail-form input[name="name"]').fill(editedName);
        await saveAndExpectTrail(page, id, { name: editedName, difficulty: 'moderate' });
        await expect(difficulty).toHaveValue('moderate');

        await difficulty.selectOption('easy');
        await saveAndExpectTrail(page, id, { name: editedName, difficulty: 'easy' });
        await expect(difficulty).toHaveValue('easy');

        await difficulty.press('Home');
        await expect(unrated).toHaveJSProperty('selected', true);
        await saveAndExpectTrail(page, id, { name: editedName, difficulty: '' });
        await expect(unrated).toHaveJSProperty('selected', true);

        await page.reload({ waitUntil: 'networkidle' });
        await expect(unrated).toHaveJSProperty('selected', true);

        await difficulty.selectOption('difficult');
        await saveAndExpectTrail(page, id, { name: editedName, difficulty: 'difficult' });
        await expect(difficulty).toHaveValue('difficult');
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
