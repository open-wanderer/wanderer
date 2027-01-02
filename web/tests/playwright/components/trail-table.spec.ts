import { expect, test } from '@playwright/test';
import { buildTrailResultControlsFixture, mountTrailResultControlsFixture } from './trail-result-controls-fixture';
import { buildTrailsPageFixture, mountTrailsPageFixture } from './trails-page-fixture';

let bundle: string;
test.beforeAll(async () => { bundle = await buildTrailResultControlsFixture(false, true); });

for (const width of [390, 1280]) {
    test(`page scrolling table at ${width}px keeps headings, names and Load more accessible`, async ({ page }) => {
        const errors: string[] = [];
        page.on('pageerror', error => errors.push(error.message));
        await page.setViewportSize({ width, height: 700 });
        const requests = await mountTrailResultControlsFixture(page, bundle, { incremental: true, realTable: true });
        // The component fixture doesn't load Tailwind's reset or utility classes.
        await page.addStyleTag({ content: `
            :root { --background: 255,255,255 }
            .p-4 { padding: 1rem } .flex { display:flex } .flex-wrap { flex-wrap:wrap }
            .w-4 { width:1rem } input { margin:0 } th { white-space:nowrap }
            .bg-secondary-hover { background:rgb(var(--secondary-hover)) }
            .result-content { padding-bottom: 800px }
        ` });
        const viewport = page.locator('.viewport');
        const bar = page.locator('.bar');
        const header = page.locator('thead th').first();
        const more = page.getByRole('button', { name: 'Load more' });
        await expect(page.locator('th:visible')).toHaveCount(9);
        await expect(page.locator('tbody tr:first-child td:visible')).toHaveCount(9);
        const selected = page.locator('tbody input').first();
        await selected.check();
        await expect(page.locator('.frame.right:not(.left)')).toHaveCount(1);
        const name = page.locator('tbody tr:first-child td:nth-child(2)');
        const before = await name.boundingBox();
        await page.evaluate(() => window.scrollTo(0, 550));
        await viewport.evaluate(el => el.scrollLeft = 120);
        await expect.poll(() => bar.evaluate(el => el.scrollLeft)).toBe(120);
        await expect(page.locator('.frame.left')).toHaveCount(1);
        await expect.poll(async () => (await header.boundingBox())!.y).toBeCloseTo(0, 0);
        expect((await name.boundingBox())!.x).toBeCloseTo(before!.x, 0);
        const trackControl = page.locator('.slider, .frame:not(:has(.slider)) .bar');
        await expect(trackControl).toBeInViewport();
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
        expect(await page.locator('table').evaluate(table => [...table.querySelectorAll('th')].every((cell, i) =>
            Math.abs(cell.getBoundingClientRect().left - table.querySelectorAll('tbody tr:first-child td')[i].getBoundingClientRect().left) < 1))).toBe(true);
        await bar.evaluate(el => el.scrollLeft = 70);
        await expect.poll(() => viewport.evaluate(el => el.scrollLeft)).toBe(70);
        await more.evaluate(el => el.scrollIntoView({ block: 'center' }));
        const scroll = await page.evaluate(() => window.scrollY);
        const track = (await trackControl.boundingBox())!;
        expect(track.y + track.height).toBeLessThanOrEqual((await more.boundingBox())!.y);
        await more.click();
        await expect(page.locator('tbody tr')).toHaveCount(96);
        await expect(selected).toBeChecked();
        expect(await viewport.evaluate(el => el.scrollLeft)).toBe(70);
        expect(await page.evaluate(() => window.scrollY)).toBe(scroll);
        const oldWidth = await viewport.evaluate(el => el.scrollWidth);
        await page.locator('main').evaluate(el => el.style.maxWidth = '320px');
        // The name cap and scrollbar proxy update in consecutive layout passes.
        await expect.poll(() => page.evaluate(previous => {
            const width = document.querySelector('.viewport')!.scrollWidth;
            return width < previous && width === document.querySelector('.bar')!.scrollWidth;
        }, oldWidth)).toBe(true);
        await page.setViewportSize({ width: 1800, height: 700 });
        await page.locator('main').evaluate(el => el.style.maxWidth = 'none');
        await expect(page.locator('.frame.left, .frame.right, .slider')).toHaveCount(0);
        expect(await viewport.evaluate(el => el.scrollWidth === el.clientWidth)).toBe(true);
        await expect(page.locator('thead')).toHaveCSS('position', 'sticky');
        await page.setViewportSize({ width: 390, height: 700 });
        await expect(page.locator('.frame.right')).toHaveCount(1);
        const singleAxis = await page.evaluate(() => CSS.supports('named-feature(single-axis-scroll-container)'));
        await expect.poll(() => page.locator('thead').evaluate(head => getComputedStyle(head).position === 'sticky'))
            .toBe(singleAxis);
        await page.evaluate(() => window.scrollTo(0, 400));
        await page.mouse.move(260, 300);
        await page.mouse.wheel(0, 180);
        await expect.poll(() => page.evaluate(() => window.scrollY)).toBeGreaterThan(450);
        await expect.poll(async () => (await header.boundingBox())!.y).toBeCloseTo(0, 0);
        await page.evaluate(() => window.scrollTo(0, document.body.scrollHeight));
        await expect(header).not.toBeInViewport();
        expect(requests).toHaveLength(2);
        expect(errors).toEqual([]);
    });
}

test('compact tables used by profile and map keep their narrow layout', async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 700 });
    await mountTrailResultControlsFixture(page, bundle, { display: 'table', items: 10, realTable: true });
    await expect(page.locator('.frame')).toHaveCount(0);
    await expect(page.locator('.fa-table-columns')).toHaveCount(0);
    await expect(page.locator('th:visible')).toHaveCount(7);
    await expect(page.locator('tbody tr:first-child td:visible')).toHaveCount(7);
});

test('named layouts preserve sorting and local visibility, prompt before switching and recover conflicts', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    await page.setViewportSize({ width: 390, height: 800 });
    const saved: any[] = [];
    await page.route('**/api/v1/trail-table-views**', route => {
        const request = route.request();
        const method = request.method();
        if (method === 'GET') return route.fulfill({ json: saved });
        const body = request.postDataJSON();
        if (method === 'POST') {
            const item = { ...body, user: 'alice', id: `view${saved.length}`, revision: 1 };
            saved.push(item);
            return route.fulfill({ json: item, status: 201 });
        }
        const index = saved.findIndex(item => request.url().endsWith('/' + item.id));
        if (saved[index].revision !== body.revision) return route.fulfill({ status: 409 });
        Object.assign(saved[index], body, { revision: body.revision + 1 });
        return route.fulfill({ json: saved[index] });
    });
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
    const resolve = () => page.evaluate(() => (window as any).fixture.requests.at(-1).resolve({
        items: [{ id: 'one', name: 'Alps' }], page: 1, totalPages: 1,
    }));
    await resolve();
    const sort = async (label: string, key: string) => {
        await page.locator('th').getByRole('button', { name: label, exact: true }).press('Enter');
        await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.at(-1).body.filter.sort)).toBe(key);
        await resolve();
        await expect(page.locator('tbody input')).toHaveCount(1);
    };
    await sort('Distanz', 'distance');
    const toggle = page.getByRole('button', { name: 'Spalten', exact: true });
    await toggle.click();
    const menu = page.locator('.column-menu');
    const select = menu.getByRole('combobox');
    const column = (name: string) => menu.getByRole('checkbox', { name, exact: true });
    const action = (name: string) => menu.getByRole('button', { name, exact: true }).click();
    const create = async (name: string) => {
        await action('Als neue Ansicht speichern');
        await menu.getByRole('textbox').fill(name);
        await action('Speichern');
        await expect(menu.getByRole('textbox')).toHaveCount(0);
    };
    const saveAs = menu.getByRole('button', { name: 'Als neue Ansicht speichern' });
    await expect(saveAs).toHaveCount(0);
    await column('Datum').uncheck();
    await expect(saveAs).toBeVisible();
    await create('Alpen');
    await expect(select).toHaveValue('view0');
    expect(saved[0].layout).not.toHaveProperty('sort');
    await expect(saveAs).toHaveCount(0);
    await expect(menu.getByRole('button', { name: 'Duplizieren' })).toHaveCount(0);
    await column('Datum').check();
    await expect(saveAs).toBeVisible();
    await select.selectOption('');
    await action('Abbrechen');
    await expect(select).toHaveValue('view0');
    await expect(column('Datum')).toBeChecked();
    await select.selectOption('');
    await action('Verwerfen');
    await expect(column('Datum')).not.toBeChecked();
    await column('Datum').check();
    await page.keyboard.press('Escape');
    await sort('Datum', 'date');
    const direction = await page.locator('th[aria-sort]').getAttribute('aria-sort');
    const last = await page.evaluate(() => (window as any).fixture.requests.length);
    await toggle.click();
    await select.selectOption('view0');
    await expect(column('Datum')).not.toBeChecked();
    await column('Tags').check();
    await select.selectOption('');
    await action('Speichern');
    await expect(select).toHaveValue('');
    await expect(column('Tags')).not.toBeChecked();
    await select.selectOption('view0');
    await expect(column('Tags')).toBeChecked();
    await column('Tags').uncheck();
    saved[0].revision++;
    await action('Speichern');
    await expect(menu.getByRole('alert')).toContainText('wurde geändert');
    await expect(column('Tags')).not.toBeChecked();
    await create('Kopie');
    await expect(select).toHaveValue('view1');
    await select.selectOption('');
    await expect(page.locator('th[aria-sort]')).toContainText('Datum');
    await expect(page.locator('th[aria-sort]')).toHaveAttribute('aria-sort', direction!);
    expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(last);
    expect(await page.evaluate(() => JSON.stringify((window as any).fixture.capture()))).not.toContain('Kopie');
});

test('named layouts keep drafts on cancelled retries and keyboard focus after writes', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    const views = ['A', 'B', 'C'].map(id => ({
        id, name: id, user: 'alice', revision: 1,
        layout: { version: 1, columns: [{ id: 'name', visible: true }] },
    }));
    let failRead = false;
    await page.route('**/api/v1/trail-table-views**', route => {
        const request = route.request();
        if (request.method() === 'GET') {
            if (failRead) {
                failRead = false;
                return route.fulfill({ status: 503 });
            }
            return route.fulfill({ json: views });
        }
        const saved = views.find(view => request.url().endsWith('/' + view.id))!;
        const body = request.postDataJSON();
        Object.assign(saved, body, { revision: body.revision + 1 });
        return route.fulfill({ json: saved });
    });
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
    const toggle = page.getByRole('button', { name: 'Spalten', exact: true });
    await toggle.click();
    const menu = page.locator('.column-menu');
    const select = menu.getByRole('combobox');
    const button = (name: string) => menu.getByRole('button', { name, exact: true });
    const distance = menu.getByRole('checkbox', { name: 'Distanz', exact: true });
    await expect(select.locator('option')).toHaveText(['Nicht ausgewählt', 'A', 'B', 'C']);
    await select.selectOption('A');
    await expect(select).toHaveValue('A');
    await expect(button('Speichern')).toBeDisabled();
    await distance.uncheck();
    failRead = true;
    await select.selectOption('B');
    await button('Verwerfen').click();
    await expect(menu.getByRole('alert')).toBeVisible();
    await button('Abbrechen').click();
    await expect(button('Erneut versuchen')).toHaveCount(0);
    failRead = true;
    await select.selectOption('B');
    await button('Verwerfen').click();
    await expect(button('Erneut versuchen')).toBeEnabled();
    await button('Erneut versuchen').press('Escape');
    await expect(menu).toBeHidden();
    await toggle.click();
    await select.selectOption('C');
    await expect(button('Verwerfen')).toBeVisible();
    await expect(button('Erneut versuchen')).toHaveCount(0);
    await button('Abbrechen').click();
    await expect(menu.getByRole('alert')).toHaveCount(0);
    await expect(select).toHaveValue('A');
    await expect(distance).not.toBeChecked();
    await expect(button('Speichern')).toBeEnabled();
    await button('Speichern').press('Enter');
    await expect(button('Speichern')).toBeDisabled();
    await expect(select).toBeFocused();
    await page.keyboard.press('Escape');
    await expect(menu).toBeHidden();
    await toggle.click();
    await select.selectOption('B');
    await expect(select).toHaveValue('B');
    await expect(select.locator('option')).toHaveText(['Nicht ausgewählt', 'A', 'B', 'C']);
    await page.keyboard.press('Escape');
    await expect(menu).toBeHidden();
});

test('creating after a failed read restores the full list and conflict reload uses the new revision', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    const saved = ['A', 'B'].map(id => ({
        id, name: id, user: 'alice', revision: 1,
        layout: { version: 1, columns: [{ id: 'name', visible: true, width: 280 }] },
    }));
    let first = true;
    await page.route('**/api/v1/trail-table-views**', route => {
        const request = route.request();
        if (first) {
            first = false;
            return route.fulfill({ status: 503 });
        }
        if (request.method() === 'GET') return route.fulfill({ json: saved });
        const body = request.postDataJSON();
        if (request.method() === 'POST') {
            const view = { ...body, user: 'alice', id: 'C', revision: 1 };
            saved.push(view);
            return route.fulfill({ json: view, status: 201 });
        }
        const current = saved[2];
        if (body.revision !== current.revision) return route.fulfill({ status: 409 });
        Object.assign(current, body, { revision: body.revision + 1 });
        return route.fulfill({ json: current });
    });
    await page.setViewportSize({ width: 1024, height: 750 });
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
    await page.evaluate(() => (window as any).fixture.requests[0].resolve({
        items: [{ id: 'one', name: 'Alps' }], page: 1, totalPages: 1,
    }));
    await page.getByRole('button', { name: 'Spalten', exact: true }).click();
    const menu = page.locator('.column-menu');
    const action = (name: string) => menu.getByRole('button', { name, exact: true }).click();
    const select = menu.getByRole('combobox');
    await expect(menu.getByRole('alert')).toBeVisible();
    await menu.getByRole('checkbox', { name: 'Tags', exact: true }).check();
    await action('Als neue Ansicht speichern');
    await menu.getByRole('textbox').fill('C');
    await action('Speichern');
    await expect(select.locator('option')).toHaveText(['Nicht ausgewählt', 'A', 'B', 'C']);
    await expect(select).toHaveValue('C');
    await expect(menu.getByRole('alert')).toHaveCount(0);
    saved[2].revision++;
    saved[2].layout.columns[0].width = 361;
    await menu.getByRole('checkbox', { name: 'Distanz', exact: true }).uncheck();
    await action('Speichern');
    await action('Neu laden');
    await expect(page.getByRole('separator', { name: 'Name: Breite' })).toHaveAttribute('aria-valuenow', '361');
    await action('Umbenennen');
    await menu.getByRole('textbox').fill('Winter');
    await action('Speichern');
    await expect(select).toContainText('Winter');
    expect(saved[2].revision).toBe(3);
});

test('a late selection cancels a drag and failed renaming restores keyboard focus', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    const view = {
        id: 'view00000000001', user: 'alice', name: 'Alpen', revision: 1,
        layout: { version: 1, columns: [{ id: 'name', visible: true }, { id: 'duration', visible: true }] },
    };
    let release!: () => void;
    const delay = new Promise<void>(resolve => { release = resolve; });
    let initial = true;
    await page.route('**/api/v1/trail-table-views**', async route => {
        if (route.request().method() === 'PUT') return route.fulfill({ status: 409 });
        if (!initial) await delay;
        initial = false;
        await route.fulfill({ json: [view] });
    });
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
    await page.getByRole('button', { name: 'Spalten', exact: true }).click();
    const menu = page.locator('.column-menu');
    const select = menu.getByRole('combobox');
    await select.selectOption(view.id);
    await expect(select).toBeDisabled();
    const grip = menu.locator('.grip').first();
    const box = (await grip.boundingBox())!;
    await page.mouse.move(box.x + 10, box.y + 12);
    await page.mouse.down();
    await page.mouse.move(box.x + 10, box.y + 50);
    await expect(menu.locator('li.dragging')).toHaveCount(1);
    release();
    await expect(select).toHaveValue(view.id);
    await page.mouse.up();
    await expect(grip).toHaveAccessibleName(/^Dauer:/);
    await expect(menu.getByRole('button', { name: 'Speichern', exact: true })).toBeDisabled();
    await menu.getByRole('button', { name: 'Umbenennen' }).click();
    const input = menu.getByRole('textbox');
    await input.fill('🌲'.repeat(101));
    await expect(input).toHaveAttribute('aria-invalid', 'true');
    await input.fill('🌲'.repeat(100));
    await expect(input).toHaveAttribute('aria-invalid', 'false');
    await input.fill('Winter');
    await input.press('Enter');
    await expect(menu.getByRole('alert')).toBeVisible();
    await expect(input).toBeFocused();
    await expect(menu.getByRole('button', { name: 'Als neue Ansicht speichern' })).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(menu).toBeHidden();
});

test('a missing switch target keeps the active draft and a deleted active view offers recovery only', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    const views = ['Alpen', 'Winter', 'Sommer'].map((name, i) => ({
        id: `view0000000000${i}`, name, user: 'alice', revision: 1,
        layout: { version: 1, columns: [{ id: 'name', visible: true }] },
    }));
    let remaining = views;
    await page.route('**/api/v1/trail-table-views**', route => route.fulfill({ json: remaining }));
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
    await page.getByRole('button', { name: 'Spalten', exact: true }).click();
    const menu = page.locator('.column-menu');
    const select = menu.getByRole('combobox');
    const action = (name: string) => menu.getByRole('button', { name, exact: true });
    await select.selectOption(views[0].id);
    await expect(select).toHaveValue(views[0].id);
    const distance = menu.getByRole('checkbox', { name: 'Distanz', exact: true });
    await distance.uncheck();
    remaining = [views[0], views[2]];
    await select.selectOption(views[1].id);
    await action('Verwerfen').click();
    await expect(menu.getByRole('alert')).toContainText('nicht mehr verfügbar');
    await expect(select).toBeEnabled();
    await expect(select).toHaveValue(views[0].id);
    await expect(distance).not.toBeChecked();
    await expect(action('Neu laden')).toHaveCount(0);
    await expect(action('Verwerfen')).toHaveCount(0);
    remaining = [];
    await select.selectOption(views[2].id);
    await action('Verwerfen').click();
    await expect(select.locator('option:checked')).toContainText('Alpen');
    await expect(select).toBeDisabled();
    await expect(distance).not.toBeChecked();
    for (const name of ['Speichern', 'Umbenennen', 'Löschen']) await expect(action(name)).toHaveCount(0);
    await expect(action('Als neue Ansicht speichern')).toBeEnabled();
    await action('Verwerfen').click();
    await expect(select).toHaveValue('');
    await expect(distance).toBeChecked();
});

test('a failed POST with full browser storage preserves the layout for a retry', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    let attempts = 0;
    const other = await page.context().newPage();
    await other.route('http://trails-page.test/**', route => route.fulfill({ contentType: 'text/html', body: '<body></body>' }));
    await other.goto('http://trails-page.test/');
    await page.bringToFront();
    await page.route('**/api/v1/trail-table-views**', async route => {
        if (route.request().method() === 'GET') return route.fulfill({ json: [] });
        if (++attempts === 1) {
            await other.evaluate(() => localStorage.setItem('trailTableLayout:user:alice', JSON.stringify({
                version: 1, columns: [{ id: 'duration', visible: false }],
            })));
            return route.fulfill({ status: 503 });
        }
        return route.fulfill({ json: { ...route.request().postDataJSON(), user: 'alice', id: 'A', revision: 1 } });
    });
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
    await page.getByRole('button', { name: 'Spalten', exact: true }).click();
    const menu = page.locator('.column-menu');
    await expect(menu.getByRole('combobox')).toBeEnabled();
    await page.evaluate(() => {
        Storage.prototype.setItem = () => { throw new DOMException('full', 'QuotaExceededError'); };
    });
    const distance = menu.getByRole('checkbox', { name: 'Distanz', exact: true });
    await distance.uncheck();
    await menu.getByRole('button', { name: 'Als neue Ansicht speichern' }).click();
    await menu.getByRole('textbox').fill('Alpen');
    const save = menu.getByRole('button', { name: 'Speichern', exact: true });
    await save.click();
    await expect(menu.getByRole('alert')).toContainText('anderen Tab');
    await expect(distance).not.toBeChecked();
    await save.click();
    await expect(menu.getByRole('combobox')).toHaveValue('A');
    await expect(distance).not.toBeChecked();
    await menu.getByRole('combobox').selectOption('');
    await expect(distance).toBeChecked();
    await expect(menu.getByRole('checkbox', { name: 'Dauer', exact: true })).not.toBeChecked();
    await other.close();
});

test('a failed creation keeps an in-flight draft separate from another tab’s newer layout', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    const other = await page.context().newPage();
    let release!: () => void;
    const delay = new Promise<void>(resolve => { release = resolve; });
    for (const tab of [page, other]) {
        await tab.route('**/api/v1/trail-table-views**', async route => {
            if (route.request().method() === 'GET') return route.fulfill({ json: [] });
            await delay;
            await route.fulfill({ status: 503 });
        });
        await mountTrailsPageFixture(tab, app, { query: 'account=alice', storage: { displayOption: 'table' } });
        await tab.getByRole('button', { name: 'Spalten', exact: true }).click();
        await expect(tab.locator('.column-menu select')).toBeEnabled();
    }
    const menu = page.locator('.column-menu');
    const checkbox = (name: string) => menu.getByRole('checkbox', { name, exact: true });
    await checkbox('Datum').uncheck();
    await expect(other.locator('.column-menu').getByRole('checkbox', { name: 'Datum', exact: true })).not.toBeChecked();
    await menu.getByRole('button', { name: 'Als neue Ansicht speichern' }).click();
    await menu.getByRole('textbox').fill('Alpen');
    await menu.getByRole('button', { name: 'Speichern', exact: true }).click();
    await expect(menu.getByRole('textbox')).toBeDisabled();
    await checkbox('Distanz').uncheck();
    await other.locator('.column-menu').getByRole('checkbox', { name: 'Dauer', exact: true }).uncheck();
    release();
    await expect(menu.getByRole('alert')).toContainText('anderen Tab');
    await expect(checkbox('Distanz')).not.toBeChecked();
    await expect(checkbox('Dauer')).toBeChecked();
    await menu.getByRole('button', { name: 'Abbrechen' }).click();
    await menu.getByRole('button', { name: 'Verwerfen' }).click();
    await expect(checkbox('Distanz')).toBeChecked();
    await expect(checkbox('Dauer')).not.toBeChecked();
    await other.close();
});

test('a stale account reports the change instead of suggesting a retry', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    await page.route('**/api/v1/trail-table-views**', route =>
        route.fulfill({ status: route.request().headers()['x-expected-user'] === 'alice' ? 412 : 500 }));
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
    await page.getByRole('button', { name: 'Spalten', exact: true }).click();
    const menu = page.locator('.column-menu');
    await expect(menu.getByRole('alert')).toContainText('Konto wurde gewechselt');
    await menu.getByRole('checkbox', { name: 'Distanz', exact: true }).uncheck();
    expect(await page.evaluate(() => localStorage.getItem('trailTableLayout:user:alice'))).toBeNull();
    await expect(menu.getByRole('button', { name: 'Erneut versuchen' })).toHaveCount(0);
    await expect(menu.getByRole('button', { name: 'Neu laden' })).toBeVisible();
});

test('a session ending during save preserves the draft and explains how to sign in again', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    const view = { id: 'A', name: 'Alpen', user: 'alice', revision: 1, layout: { version: 1, columns: [] } };
    await page.route('**/api/v1/trail-table-views**', route =>
        route.fulfill(route.request().method() === 'GET' ? { json: [view] } : { status: 401 }));
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table', 'trailTableView:alice': 'A' } });
    await page.getByRole('button', { name: 'Spalten', exact: true }).click();
    const menu = page.locator('.column-menu');
    await expect(menu.getByRole('combobox')).toHaveValue('A');
    const distance = menu.getByRole('checkbox', { name: 'Distanz', exact: true });
    await distance.uncheck();
    await menu.getByRole('button', { name: 'Speichern', exact: true }).click();
    await expect(menu.getByRole('alert')).toContainText('nicht mehr angemeldet');
    await expect(menu.getByRole('button', { name: 'Neu laden' })).toBeVisible();
    await expect(distance).not.toBeChecked();
});

test('the view selector and fit button stay above the scrolling column list', async ({ page }) => {
    const app = await buildTrailsPageFixture(false, true);
    await page.setViewportSize({ width: 390, height: 900 });
    await page.route('**/api/v1/trail-table-views**', route => route.fulfill({ json: [] }));
    await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
    await page.getByRole('button', { name: 'Spalten', exact: true }).click();
    const menu = page.locator('.column-menu');
    const selector = menu.getByRole('combobox');
    await expect(selector).toBeEnabled();
    const fit = menu.getByRole('button', { name: 'Alle Spalten an Inhalt anpassen' });
    await expect(fit).toBeDisabled();
    const list = menu.locator('ol');
    const top = await selector.boundingBox();
    const fitBox = await fit.boundingBox();
    expect(fitBox!.y + fitBox!.height).toBeLessThanOrEqual((await list.boundingBox())!.y);
    expect(await list.evaluate(el => el.clientHeight / el.children[0].clientHeight)).toBeCloseTo(11);
    const grip = menu.getByRole('button', { name: /^Distanz:/ });
    await grip.focus();
    for (let i = 0; i < 14; i++) await page.keyboard.press('ArrowDown');
    await expect(grip).toBeFocused();
    await expect(grip).toBeInViewport({ ratio: .99 });
    expect(await list.evaluate(el => el.scrollTop)).toBeGreaterThan(0);
    expect(await selector.boundingBox()).toEqual(top);
    expect(await fit.boundingBox()).toEqual(fitBox);
    await page.setViewportSize({ width: 480, height: 300 });
    await expect.poll(() => list.evaluate(el => el.scrollHeight === el.clientHeight)).toBe(true);
    await grip.scrollIntoViewIfNeeded();
    await expect(grip).toBeInViewport({ ratio: .99 });
    expect(await menu.evaluate(el => el.scrollTop)).toBeGreaterThan(0);
});

test.describe('named layouts on touch screens', () => {
    test.use({ hasTouch: true });
    test('a fresh browser starts locally; reload restores the chosen view until deletion', async ({ page }) => {
        const app = await buildTrailsPageFixture(false, true);
        await page.setViewportSize({ width: 390, height: 700 });
        const saved = [{
            id: 'one', name: 'Alpen', user: 'alice', revision: 1,
            layout: { version: 1, columns: [{ id: 'name', visible: true }, { id: 'distance', width: 190, visible: true }] },
        }];
        await page.route('**/api/v1/trail-table-views**', route => route.fulfill({ json: saved }));
        await mountTrailsPageFixture(page, app, { query: 'account=alice', storage: { displayOption: 'table' } });
        const open = async () => {
            await page.evaluate(() => {
                document.documentElement.classList.add('dark');
                (window as any).fixture.requests[0].resolve({ items: [{ id: '1', name: 'Tour' }], page: 1, totalPages: 1 });
            });
            await page.getByRole('button', { name: 'Spalten', exact: true }).tap();
            await expect(page.getByRole('combobox')).toBeEnabled();
        };
        await open();
        await expect(page.getByRole('combobox')).toHaveValue('');
        await expect(page.getByRole('separator', { name: 'Distanz: Breite' })).toHaveAttribute('aria-valuenow', '128');
        await page.getByRole('combobox').selectOption('one');
        await expect(page.getByRole('separator', { name: 'Distanz: Breite' })).toHaveAttribute('aria-valuenow', '190');
        const distance = page.getByRole('checkbox', { name: 'Distanz', exact: true });
        await distance.tap();
        await expect(page.getByRole('button', { name: 'Speichern', exact: true })).toBeEnabled();
        const reload = async () => {
            await page.reload();
            await page.addScriptTag({ content: app });
            await open();
        };
        await reload();
        await expect(distance).toBeChecked();
        await expect(page.getByRole('combobox')).toHaveValue('one');
        saved.pop();
        await reload();
        await expect(page.getByRole('combobox')).toHaveValue('');
        await expect(page.getByRole('separator', { name: 'Distanz: Breite' })).toHaveAttribute('aria-valuenow', '128');
    });
});

test.describe('real trails page with search, table, shares and Tailwind', () => {
    let app: string;
    test.beforeAll(async () => { app = await buildTrailsPageFixture(false, true); });
    test.beforeEach(async ({ page }) => {
        await page.setViewportSize({ width: 390, height: 700 });
        await mountTrailsPageFixture(page, app, { storage: { displayOption: 'table', searchLayout: { position: 'left' } } });
        await page.evaluate(() => {
            document.documentElement.classList.add('light');
            const actor = { username: 'wanderer', preferred_username: 'wanderer', is_local: true, icon: 'data:image/gif;base64,R0lGODlhAQABAAD/ACwAAAAAAQABAAACADs=' };
            const items = Array.from({ length: 48 }, (_, id) => ({
                id: `${id}`, name: `Lange Bergwanderung über den Herzogstand und Heimgarten ${id}`,
                distance: 15300, elevation_gain: 1350, duration: 12345, difficulty: 'difficult',
                ...(id === 0 ? { elevation_loss: 0, moving_duration: 3660, completed: true, public: true,
                    location: 'Garmisch-Partenkirchen '.repeat(12), domain: 'remote.example' } : {}),
                ...(id === 1 ? { duration: 0, moving_duration: 0, completed: false, public: false,
                    category: 'category-id', subcategory: 'subcategory-id', tags: ['tag-id'] } : {}),
                created: '2026-03-01', date: '2026-04-04', author: 'tester',
                expand: { author: id === 0 ? { ...actor, is_local: false, domain: 'remote.example' } : actor,
                    ...(id === 0 ? { searchLabels: { category: 'Hiking', subcategory: 'Winter', tags: ['Berg', 'See', 'Gipfel', 'Wald', 'Schnee'] } } : {}),
                    ...(id === 15 ? { searchLabels: { tags: Array.from({ length: 80 }, (_, i) => `Tag ${i}`) } } : {}),
                    trail_share_via_trail: [15, 47].includes(id)
                    ? [{ permission: 'view', expand: { actor } }, { permission: 'edit', expand: { actor } }] : [] },
            }));
            (window as any).fixture.requests[0].resolve({ items, page: 1, totalPages: 2 });
        });
        await expect(page.locator('tbody input')).toHaveCount(48);
        await page.evaluate(() => document.fonts.ready);
    });

    test('pinned header keeps both top corners rounded at the visible table edges', async ({ page }) => {
        await page.evaluate(() => document.documentElement.classList.add('light'));
        await page.evaluate(() => window.scrollTo(0, 400));
        const viewport = page.locator('.viewport');
        for (const x of [0, 160, 10000]) {
            await viewport.evaluate((el, x) => el.scrollLeft = x, x);
            await expect.poll(() => viewport.evaluate(el => {
                const { left, right } = el.getBoundingClientRect();
                const hit = (x: number, y: number) => document.elementFromPoint(x, y);
                return [left + 2, right - 2].every(x => hit(x, 16)?.closest('th') != null)
                    && hit(left + 65, 24)?.closest('th') === el.closest('.frame')!.querySelector('th:nth-child(2)');
            })).toBe(true);
            // Check painted corners, since the decorative mask ignores pointer events.
            const image = await page.screenshot({ clip: { x: 0, y: 0, width: 390, height: 24 } });
            expect(await viewport.evaluate(async (el, png) => {
                const { left, right } = el.getBoundingClientRect();
                const bitmap = new Image();
                bitmap.src = `data:image/png;base64,${png}`;
                await bitmap.decode();
                const canvas = document.createElement('canvas');
                canvas.width = 390;
                const ctx = canvas.getContext('2d')!;
                ctx.drawImage(bitmap, 0, 0, 390, 24);
                const pixel = (x: number, y: number) => ctx.getImageData(x, y, 1, 1).data.join();
                // Include the one-pixel frame outside the viewport.
                return [left - 1, left + 2, right - 2, right].every(x =>
                    pixel(x, 1) === pixel(1, 1) && pixel(x, 17) !== pixel(1, 1)
                );
            }, image.toString('base64'))).toBe(true);
        }
    });

    test('keyboard focus stays between header and scroll control in both directions', async ({ page }) => {
        const inputs = page.locator('tbody input');
        const slider = page.getByRole('slider', { name: 'Tabelle horizontal scrollen' });
        if (await slider.count()) {
            await slider.press('ArrowRight');
            await expect.poll(() => page.locator('.viewport').evaluate(el => el.scrollLeft)).toBeGreaterThan(0);
            await page.keyboard.press('Tab');
            await expect(page.locator('.viewport')).toBeFocused();
        }
        for (const [direction, offset, index] of [['Shift+Tab', 15, 9], ['Tab', 682, 11]] as const) {
            await inputs.nth(10).focus();
            const target = inputs.nth(index);
            await target.evaluate((el, y) => window.scrollBy(0, el.getBoundingClientRect().top - y), offset);
            await page.keyboard.press(direction);
            await expect(target).toBeFocused();
            await expect.poll(() => target.evaluate(el => {
                const r = el.getBoundingClientRect();
                return document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2) === el;
            })).toBe(true);
        }
    });

    test('shared trails show unclipped information above adjacent cells', async ({ page }) => {
        await page.locator('.viewport').evaluate(el => el.scrollLeft = 160);
        const triggers = page.getByRole('button', { name: 'Geteilt' });
        await expect(triggers).toHaveCount(2);
        for (const trigger of await triggers.all()) {
            await trigger.evaluate(el => el.scrollIntoView({ block: 'center' }));
            await trigger.hover();
            const menu = page.locator('ul:popover-open');
            await expect(menu).toBeVisible();
            expect(await menu.evaluate(el => {
                const r = el.getBoundingClientRect();
                return r.left >= 0 && r.right <= innerWidth && r.top >= 0 && r.bottom <= innerHeight &&
                    [...el.children].every(item => {
                        const box = item.getBoundingClientRect();
                        return item.contains(document.elementFromPoint(box.left + 10, box.bottom - 5));
                    });
            })).toBe(true);
            await page.keyboard.press('Escape');
            await expect(menu).toHaveCount(0);
        }
    });

    test('the share popover closes during continuous scrolling, before scrolling stops', async ({ page }) => {
        const trigger = page.locator('.trail-share-info button').first();
        await trigger.evaluate(el => el.scrollIntoView({ block: 'center' }));
        await trigger.focus();
        await expect(trigger).toHaveAttribute('aria-expanded', 'true');
        const state = await trigger.evaluate(async el => {
            for (let i = 0; i < 30; i++) {
                await new Promise(requestAnimationFrame);
                window.scrollBy(0, 20);
            }
            return { offscreen: el.getBoundingClientRect().bottom < 0, expanded: el.getAttribute('aria-expanded') };
        });
        expect(state).toEqual({ offscreen: true, expanded: 'false' });
    });

    test('revealing a focused share trigger keeps its popover open', async ({ page }) => {
        const trigger = page.locator('.trail-share-info button').first();
        await page.locator('tbody input').nth(16).focus();
        await trigger.evaluate(el => window.scrollBy(0, el.getBoundingClientRect().top - 15));
        await page.keyboard.press('Shift+Tab');
        await expect(trigger).toBeFocused();
        await expect.poll(async () => (await trigger.boundingBox())!.y).toBeGreaterThan(50);
        await expect(page.locator('ul:popover-open')).toBeVisible();
        await trigger.evaluate(el => window.scrollBy(0, el.getBoundingClientRect().top - 5));
        await expect(trigger).toHaveAttribute('aria-expanded', 'false');
    });

    test.describe('touch selection', () => {
        test.use({ hasTouch: true });
        test('a tap on the grip offers single-tap moves', async ({ page }) => {
            await page.getByRole('button', { name: 'Spalten', exact: true }).tap();
            const grips = page.locator('.column-menu .grip');
            await grips.first().tap();
            const row = page.locator('li:has(.grip[aria-expanded=true])');
            await row.locator('button:has(.fa-arrow-down)').tap();
            await expect(grips.nth(1)).toHaveAccessibleName(/^Distanz:/);
            await expect(page.locator('.column-menu [role=status]')).toHaveText(/^Distanz: 3 \//);
            await row.locator('button:has(.fa-arrow-up)').tap();
            await expect(grips.first()).toHaveAccessibleName(/^Distanz:/);
        });
        test('frozen cells stay opaque after tapping a checkbox', async ({ page }) => {
            await page.evaluate(() => document.documentElement.classList.add('light'));
            await page.locator('.viewport').evaluate(el => el.scrollLeft = 150);
            await page.locator('tbody input').first().tap();
            await expect(page.locator('tbody td:nth-child(2)').first()).toHaveCSS('background-color', /^rgb\(/);
        });
    });

    test('sidebar and failed load followed by retry preserve table position', async ({ page }) => {
        await page.setViewportSize({ width: 1100, height: 700 });
        await expect(page.locator('.search-side .filter-sidebar')).toBeVisible();
        const viewport = page.locator('.viewport');
        await viewport.evaluate(el => el.scrollLeft = 90);
        await page.getByRole('button', { name: 'Mehr laden' }).click();
        await page.evaluate(() => (window as any).fixture.requests[1].reject(new Error('offline')));
        await page.getByRole('button', { name: 'Erneut versuchen' }).click();
        await page.evaluate(() => (window as any).fixture.requests[2].resolve({
            items: [{ id: 'next', name: 'Nächste Tour' }], page: 2, totalPages: 2,
        }));
        await expect(page.locator('tbody tr')).toHaveCount(49);
        expect(await viewport.evaluate(el => el.scrollLeft)).toBe(90);
    });

    test('share focus survives scrolling both axes but closes when resized out of view', async ({ page }) => {
        await page.getByRole('button', { name: 'Spalten', exact: true }).click();
        await page.locator('.column-menu').getByRole('checkbox', { name: 'Sichtbarkeit' }).check();
        await page.keyboard.press('Escape');
        const trigger = page.locator('.trail-share-info button').first();
        const settle = () => page.evaluate(async () => {
            for (let i = 0; i < 4; i++) await new Promise(requestAnimationFrame);
        });
        for (const top of [15, 670]) {
            await page.locator('tbody input').nth(16).focus();
            await settle();
            await trigger.evaluate((el, y) => {
                document.querySelector('.viewport')!.scrollLeft = 0;
                window.scrollBy(0, el.getBoundingClientRect().top - y);
            }, top);
            await settle();
            await page.keyboard.press('Shift+Tab');
            await expect(trigger).toBeFocused();
            await settle();
            await expect(trigger).toHaveAttribute('aria-expanded', 'true');
        }
        await page.setViewportSize({ width: 1900, height: 700 });
        await page.locator('.viewport').evaluate(el => el.scrollLeft = el.scrollWidth);
        await trigger.evaluate(el => el.scrollIntoView({ block: 'center', inline: 'end' }));
        await trigger.click();
        await expect(trigger).toHaveAttribute('aria-expanded', 'true');
        await page.setViewportSize({ width: 390, height: 700 });
        await expect(trigger).toHaveAttribute('aria-expanded', 'false');
    });

    test('scrolling the visibility column away dismisses its share information', async ({ page }) => {
        await page.getByRole('button', { name: 'Spalten', exact: true }).click();
        await page.locator('.column-menu').getByRole('checkbox', { name: 'Sichtbarkeit' }).check();
        await page.keyboard.press('Escape');
        const trigger = page.locator('.trail-share-info button').first();
        await trigger.evaluate(el => el.scrollIntoView({ block: 'center', inline: 'end' }));
        await trigger.focus();
        // Let the table finish revealing the focused button before scrolling it away.
        await page.evaluate(() => new Promise(requestAnimationFrame));
        await expect(trigger).toBeInViewport();
        await expect(page.locator('ul:popover-open')).toBeVisible();
        await page.locator('.viewport').evaluate(el => el.scrollLeft = 0);
        await expect(trigger).not.toBeInViewport();
        await expect(page.locator('ul:popover-open')).toHaveCount(0);
    });

    test('leaving a long tag popover keeps keyboard focus visible in both directions', async ({ page }) => {
        await page.getByRole('button', { name: 'Spalten', exact: true }).click();
        for (const name of ['Tags', 'Sichtbarkeit']) {
            await page.locator('.column-menu').getByRole('checkbox', { name, exact: true }).check();
        }
        await page.keyboard.press('Escape');
        const row = page.locator('tbody tr').nth(15);
        const tags = row.getByRole('button', { name: /^Tags:/ });
        const detail = row.locator('.detail:popover-open');
        for (const reverse of [false, true]) {
            await tags.press('Enter');
            await expect(detail).toContainText('Tag 79');
            if (!reverse) {
                await page.keyboard.press('Tab');
                // Firefox also tabs to the scrollable popover itself.
                if (await detail.evaluate(el => el === document.activeElement)) await page.keyboard.press('Tab');
                await expect(detail.getByRole('button')).toBeFocused();
            }
            await page.keyboard.press(reverse ? 'Shift+Tab' : 'Tab');
            const target = reverse ? row.locator('input') : row.getByRole('button', { name: 'Geteilt' });
            await expect(target).toBeFocused();
            await expect(detail).toHaveCount(0);
            await expect.poll(() => target.evaluate(el => {
                const box = el.getBoundingClientRect();
                return el.contains(document.elementFromPoint(box.x + box.width / 2, box.y + box.height / 2));
            })).toBe(true);
        }
    });

    test('optional properties use loaded data, preserve zeroes and only sort by descent', async ({ page }) => {
        await page.setViewportSize({ width: 1280, height: 700 });
        await page.getByRole('button', { name: 'Spalten', exact: true }).click();
        const optional = page.locator('.column-menu li:nth-child(n+9) input');
        await expect(optional).toHaveCount(8);
        for (const checkbox of await optional.all()) {
            await expect(checkbox).not.toBeChecked();
            await checkbox.check();
        }
        await page.keyboard.press('Escape');
        await expect(page.locator('th')).toHaveCount(17);
        await expect(page.locator('th:nth-child(n+10) button')).toHaveCount(1);
        const row = page.locator('tbody tr').first();
        const cells = row.locator('td');
        await expect(cells.nth(1).locator('img, .public-icon')).toHaveCount(0);
        await expect(cells.nth(3)).toHaveText('01h 01m');
        await expect(cells.nth(9)).toHaveText('0 m');
        await expect(cells.nth(10)).toHaveText('Hiking');
        await expect(cells.nth(11)).toHaveText('Winter');
        await expect(cells.nth(13)).toContainText('@wanderer@remote.example');
        await expect(cells.nth(14).getByRole('button')).toContainText('+3');
        await expect(cells.nth(15)).toHaveText('Abgeschlossen');
        await expect(cells.nth(16).getByRole('img')).toHaveAccessibleName('Öffentlich');
        const second = page.locator('tbody tr').nth(1).locator('td');
        for (const index of [9, 10, 11, 12, 14]) await expect(second.nth(index)).toHaveText('–');
        await expect(second.nth(3)).toHaveText('00h 00m');
        await expect(second.nth(15)).toHaveText('Nicht abgeschlossen');
        await expect(second.nth(16).getByRole('img')).toHaveAccessibleName('Privat');
        await expect(page.locator('tbody td:nth-child(17)').getByRole('button', { name: 'Geteilt' })).toHaveCount(2);
        await row.locator('input').check();
        await cells.nth(14).getByRole('button').press('Enter');
        await expect(page.locator('[popover]:popover-open')).toContainText('Schnee');
        await page.keyboard.press('Escape');
        await expect(row.locator('input')).toBeChecked();
        await page.evaluate(() => (window as any).fixture.updateTrails([{
            id: '0', tags: ['tag-id'], category: 'cat-id', subcategory: '',
            expand: { tags: [{ name: 'Alpin' }], category: { name: 'Run', icon: 'person-running', translations: { de: { name: 'Laufen' } } } },
        }]));
        await expect(cells.nth(10)).toHaveText('Laufen');
        await expect(cells.nth(10).locator('.fa-person-running')).toHaveCount(1);
        await expect(cells.nth(11)).toHaveText('–');
        await expect(cells.nth(14).getByRole('button')).toHaveText('Alpin');
        await expect(cells.nth(13)).toContainText('@wanderer@remote.example');
        expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
        await page.locator('th:nth-child(10) button').press('Enter');
        await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.at(-1).body.filter.sort)).toBe('elevation_loss');
    });

    test('keyboard column changes preserve selection, hidden widths and active sorting', async ({ page }) => {
        const trigger = page.getByRole('button', { name: 'Spalten', exact: true });
        const panel = page.getByRole('group', { name: 'Spalten' });
        const distance = page.getByRole('separator', { name: 'Distanz: Breite' });
        const row = page.locator('tbody tr').first();
        const original = await row.locator('td').allTextContents();
        await distance.press('ArrowRight');
        await row.locator('input').check();
        await trigger.press('ArrowDown');
        await expect(panel.getByLabel('Distanz', { exact: true })).toBeFocused();
        await expect(panel.getByLabel('Name', { exact: true })).toBeDisabled();
        const handle = panel.getByRole('button', { name: /^Distanz:/ });
        await handle.press('ArrowDown');
        await expect(handle).toBeFocused();
        await handle.press('ArrowUp');
        await expect(page.locator('th').nth(2)).toHaveText('Distanz');
        await handle.press('ArrowDown');
        await expect(page.locator('th').nth(2)).toHaveText('Dauer');
        await expect(row.locator('td').nth(2)).toHaveText(original[3]);
        await expect(row.locator('td').nth(3)).toHaveText(original[2]);
        await panel.getByLabel('Distanz', { exact: true }).press('Space');
        await panel.getByText('Erstellungsdatum', { exact: true }).click();
        await expect(page.locator('th')).toHaveCount(7);
        await expect(page.locator('th[aria-sort]')).toHaveCount(0);
        await expect(row.locator('input')).toBeChecked();
        await panel.getByRole('button', { name: 'Alle Spalten an Inhalt anpassen' }).press('Enter');
        await expect(panel).toBeVisible();
        await page.getByRole('button', { name: /^Sortieren:/ }).click();
        await expect(panel).toBeHidden();
        await expect(page.getByRole('radio', { name: 'Erstellungsdatum' })).toBeChecked();
        await page.keyboard.press('Escape');
        await trigger.click();
        await panel.getByText('Distanz', { exact: true }).click();
        await expect(distance).toHaveAttribute('aria-valuenow', '138');
        await expect(page.locator('th').nth(3)).toHaveText('Distanz');
        await expect(page.locator('th')).toHaveCount(8);
        await panel.getByText('Erstellungsdatum', { exact: true }).click();
        await handle.press('ArrowUp');
        await expect(panel).toBeVisible();
        await page.keyboard.press('Escape');
        await expect(trigger).toBeFocused();
        await expect(page.locator('th')).toHaveCount(9);
        await expect(page.locator('th').nth(2)).toHaveText('Distanz');
        expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
    });

    test('drag order and visibility survive view changes and reload including placeholders', async ({ page }) => {
        const trigger = page.getByRole('button', { name: 'Spalten', exact: true });
        await trigger.click();
        const panel = page.getByRole('group', { name: 'Spalten' });
        const grips = panel.locator('.grip');
        await grips.nth(1).dragTo(grips.first());
        await panel.getByText('Schwierigkeit', { exact: true }).click();
        await page.keyboard.press('Escape');
        await expect(page.locator('th').nth(2)).toHaveText('Dauer');
        await expect(page.locator('th')).toHaveCount(8);
        const view = page.getByRole('button', { name: /^Ansicht:/ });
        await view.click();
        await page.getByRole('radio', { name: /Liste/ }).check();
        await expect(trigger).toHaveCount(0);
        await page.keyboard.press('Escape');
        await view.click();
        await page.getByRole('radio', { name: 'Tabelle', exact: true }).check();
        await page.keyboard.press('Escape');
        await expect(page.locator('th').nth(2)).toHaveText('Dauer');
        await expect(page.locator('th')).toHaveCount(8);
        await page.reload();
        await page.addScriptTag({ content: app });
        await expect(page.locator('th').nth(2)).toHaveText('Dauer');
        await expect(page.locator('tbody tr:first-child td')).toHaveCount(8);
        await page.evaluate(() => (window as any).fixture.requests[0].resolve({
            items: [{ id: 'later', name: 'Tour', duration: 12345 }], page: 1, totalPages: 1,
        }));
        await expect(page.locator('tbody input')).toHaveCount(1);
        await expect(page.locator('tbody td')).toHaveCount(8);
        await expect(page.locator('tbody td').nth(2)).toHaveText('03h 25m');
    });

    test('repairs partial layouts and resizes the correct reordered column', async ({ page }) => {
        await page.evaluate(() => localStorage.setItem('trailTableLayout:guest', JSON.stringify({
            version: 1, columns: [
                { id: 'created', width: 260 }, { id: 'unknown' }, { id: 'created', visible: false },
                { id: 'distance', visible: false, width: 195 }, { id: 'name', visible: false },
            ],
        })));
        await page.reload();
        await page.addScriptTag({ content: app });
        await page.evaluate(() => (window as any).fixture.requests[0].resolve({
            items: [{ id: 'first', name: 'Tour', created: '2026-03-01' }], page: 1, totalPages: 1,
        }));
        await expect(page.locator('th')).toHaveCount(8);
        await expect(page.locator('th').nth(1)).toHaveText('Name');
        const handle = page.getByRole('separator').nth(1);
        await expect(handle).toHaveAccessibleName('Erstellungsdatum: Breite');
        await handle.press('ArrowRight');
        await expect(handle).toHaveAttribute('aria-valuenow', '270');
        await handle.press('Enter');
        const stored = await page.evaluate(() => JSON.parse(localStorage.getItem('trailTableLayout:guest')!).columns);
        expect(stored[1].id).toBe('created');
        expect(stored[1].width).toBeLessThan(270);
        expect(stored[2]).toEqual({ id: 'distance', visible: false, width: 195 });
        expect(stored).toHaveLength(16);
        expect(stored.slice(8).every((item: any) => !item.visible)).toBe(true);
        await expect(page.locator('tbody td').nth(2)).toHaveCSS('width', `${stored[1].width}px`);
    });

    test('the resize handle does not change the accessible column name', async ({ page }) => {
        const header = page.getByRole('columnheader', { name: 'Schwierigkeit', exact: true });
        await expect(header).toBeVisible();
        await expect(header.getByRole('button')).toHaveAccessibleName('Schwierigkeit');
        await expect(header.getByRole('separator')).toHaveAccessibleName('Schwierigkeit: Breite');
    });

    test('drag, keyboard resizing and auto-fit do not sort or refetch', async ({ page }) => {
        await page.setViewportSize({ width: 1280, height: 700 });
        const distance = page.getByRole('separator', { name: 'Distanz: Breite' });
        const duration = page.getByRole('separator', { name: 'Dauer: Breite' });
        const widths = () => page.locator('th').evaluateAll(cells => cells.map(c => c.getBoundingClientRect().width));
        await expect(distance).toHaveAttribute('aria-valuenow', '128');
        const grip = (await distance.boundingBox())!;
        await page.mouse.move(grip.x + 5, grip.y + 10);
        await page.mouse.down();
        await page.mouse.move(grip.x + 65, grip.y + 10, { steps: 4 });
        await expect(distance).toHaveCSS('outline-style', 'none');
        expect(await distance.evaluate(el => getComputedStyle(el, '::after').width)).toBe('2px');
        await page.mouse.up();
        await expect(distance).toHaveAttribute('aria-valuenow', '188');
        await duration.press('ArrowRight');
        await expect(duration).toBeFocused();
        expect(await duration.evaluate(el => getComputedStyle(el, '::after').width)).toBe('2px');
        expect((await widths()).slice(2, 4)).toEqual([188, 138]);
        await distance.dblclick();
        const fit = (await widths())[2];
        expect(fit).toBeLessThan(188);
        await distance.press('ArrowRight');
        expect((await widths())[2]).toBe(fit + 10);
        await distance.press('Enter');
        expect((await widths())[2]).toBe(fit);
        await page.getByRole('button', { name: 'Spalten', exact: true }).click();
        await page.getByRole('button', { name: 'Alle Spalten an Inhalt anpassen' }).click();
        await page.keyboard.press('Escape');
        const fitted = await widths();
        expect(fitted[1]).toBeGreaterThan(280);
        expect(fitted[3]).toBeLessThan(138);
        expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
        await page.getByRole('button', { name: 'Mehr laden' }).click();
        await page.evaluate(() => (window as any).fixture.requests[1].resolve({
            items: [{ id: 'later', name: 'Lange Tour '.repeat(50) }], page: 2, totalPages: 2,
        }));
        await expect(page.locator('tbody tr')).toHaveCount(49);
        expect(await widths()).toEqual(fitted);
        await page.evaluate(() => scrollTo(0, 0));
        await page.getByRole('button', { name: 'Distanz', exact: true }).press('Enter');
        await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.at(-1).body.filter.sort)).toBe('distance');
    });

    test('restores a manual width after remount and clamps only the visible name on mobile', async ({ page }) => {
        await page.setViewportSize({ width: 1280, height: 700 });
        const name = page.getByRole('separator', { name: 'Name: Breite' });
        await expect(name).toHaveAttribute('aria-valuenow', '280');
        await name.press('ArrowRight');
        await expect(name).toHaveAttribute('aria-valuenow', '290');
        await page.setViewportSize({ width: 390, height: 700 });
        await expect.poll(() => name.evaluate(el => Number(el.getAttribute('aria-valuenow')))).toBeLessThan(180);
        const distance = page.getByRole('separator', { name: 'Distanz: Breite' });
        await distance.press('ArrowLeft');
        const layout = await page.evaluate(() => localStorage.getItem('trailTableLayout:guest'));
        expect(JSON.parse(layout!).columns[0]).toMatchObject({ id: 'name', width: 290 });
        expect(JSON.parse(layout!).columns[1]).toMatchObject({ id: 'distance', width: 118 });
        await page.reload();
        await page.addScriptTag({ content: app });
        await expect.poll(() => page.locator('th').nth(2).evaluate(el => el.getBoundingClientRect().width)).toBe(118);
    });

    test('a second tab reordering or hiding the focused column preserves keyboard navigation', async ({ page }) => {
        const other = await page.context().newPage();
        await other.route('http://trails-page.test/**', route => route.fulfill({ contentType: 'text/html', body: '<body></body>' }));
        await other.goto('http://trails-page.test/');
        await page.bringToFront();
        const distance = page.getByRole('separator', { name: 'Distanz: Breite' });
        await distance.press('ArrowRight');
        const update = (visible: boolean) => other.evaluate(visible => {
            const columns = ['name', 'duration', 'difficulty', 'distance'].map(id =>
                ({ id, visible: id !== 'distance' || visible }));
            localStorage.setItem('trailTableLayout:guest', JSON.stringify({ version: 1, columns }));
        }, visible);
        await update(true);
        await expect(page.locator('th').nth(4).getByRole('separator')).toHaveAccessibleName('Distanz: Breite');
        await expect(distance).toBeFocused();
        await expect(distance).toBeInViewport();
        await update(false);
        await expect(distance).toHaveCount(0);
        await expect(page.locator('.viewport')).toBeFocused();
        await page.getByRole('button', { name: 'Spalten', exact: true }).click();
        const checkbox = page.locator('.column-menu').getByRole('checkbox', { name: 'Distanz', exact: true });
        await checkbox.focus();
        await other.evaluate(() => localStorage.removeItem('trailTableLayout:guest'));
        await expect(checkbox).toBeChecked();
        await expect(checkbox).toBeFocused();
        await update(true);
        await expect(page.locator('th').nth(4).getByRole('separator')).toHaveAccessibleName('Distanz: Breite');
        await expect(checkbox).toBeFocused();
        await other.close();
    });

    test('an external layout change cancels a resize in progress', async ({ page }) => {
        const distance = page.getByRole('separator', { name: 'Distanz: Breite' });
        const box = (await distance.boundingBox())!;
        await page.mouse.move(box.x + 5, box.y + 10);
        await page.mouse.down();
        await page.mouse.move(box.x - 15, box.y + 10);
        await expect(distance).toHaveAttribute('aria-valuenow', '108');
        await page.evaluate(() => {
            const key = 'trailTableLayout:guest';
            const value = JSON.stringify({ version: 1, columns: [
                { id: 'name', visible: true }, { id: 'distance', visible: true, width: 140 },
            ] });
            localStorage.setItem(key, value);
            window.dispatchEvent(new StorageEvent('storage', { key, newValue: value, storageArea: localStorage }));
        });
        await expect(distance).toHaveAttribute('aria-valuenow', '140');
        await page.mouse.move(box.x + 15, box.y + 10);
        await page.mouse.up();
        await expect(distance).toHaveAttribute('aria-valuenow', '140');
    });

    test('tabbing between pinned checkboxes preserves horizontal position', async ({ page }) => {
        const viewport = page.locator('.viewport');
        await page.locator('tbody input').first().focus();
        const left = await viewport.evaluate(el => { el.scrollLeft = 750; return el.scrollLeft; });
        expect(left).toBeGreaterThan(300);
        await page.keyboard.press('Tab');
        await expect(page.locator('tbody input').nth(1)).toBeFocused();
        expect(await viewport.evaluate(el => el.scrollLeft)).toBe(left);
    });

    test('auto-fit keeps the divider clear of the frozen columns', async ({ page }) => {
        const distance = page.getByRole('separator', { name: 'Distanz: Breite' });
        for (let i = 0; i < 28; i++) await distance.press('ArrowRight');
        await page.locator('.viewport').evaluate(el => el.scrollLeft = 280);
        // Wait for the grip to settle after keyboard resizing and scrolling.
        await distance.hover({ position: { x: 5, y: 10 } });
        const box = (await distance.boundingBox())!;
        await page.mouse.down();
        await page.mouse.move(box.x - 155, box.y + 10);
        await page.mouse.up();
        await expect(distance).toHaveAttribute('aria-valuenow', '240');
        await expect.poll(() => distance.evaluate(el => el.getBoundingClientRect().left >=
            document.querySelector('th:nth-child(2)')!.getBoundingClientRect().right)).toBe(true);
        await distance.dblclick();
        await expect.poll(() => distance.evaluate(el => {
            const box = el.getBoundingClientRect();
            return box.left >= document.querySelector('th:nth-child(2)')!.getBoundingClientRect().right &&
                Number(el.getAttribute('aria-valuenow')) < 240;
        })).toBe(true);
    });

    test('wide tables redistribute space to the name only after releasing the grip', async ({ page }) => {
        await page.setViewportSize({ width: 1900, height: 700 });
        await page.getByRole('button', { name: /^Ansicht:/ }).click();
        await page.getByRole('switch', { name: 'Ganze Breite' }).click();
        await page.keyboard.press('Escape');
        const name = page.locator('th').nth(1);
        await expect.poll(async () => (await name.boundingBox())!.width).toBeGreaterThan(280);
        const before = (await name.boundingBox())!.width;
        const previous = await page.evaluate(() => localStorage.getItem('trailTableLayout:guest'));
        await name.getByRole('separator').press('ArrowLeft');
        expect(await page.evaluate(() => localStorage.getItem('trailTableLayout:guest'))).toBe(previous);
        const distance = page.getByRole('separator', { name: 'Distanz: Breite' });
        const grip = (await distance.boundingBox())!;
        await page.mouse.move(grip.x + 5, grip.y + 10);
        await page.mouse.down();
        await page.mouse.move(grip.x + 65, grip.y + 10);
        await expect.poll(async () => (await distance.boundingBox())!.x).toBeCloseTo(grip.x + 60, 0);
        expect((await name.boundingBox())!.width).toBe(before);
        await page.mouse.up();
        await expect(distance).toHaveAttribute('aria-valuenow', '188');
        expect((await name.boundingBox())!.width).toBe(before - 60);
        await page.mouse.move(grip.x + 5, grip.y + 10);
        await page.mouse.down();
        await page.mouse.move(grip.x - 75, grip.y + 10);
        expect((await name.boundingBox())!.width).toBe(before - 60);
        await page.mouse.up();
        await expect(distance).toHaveAttribute('aria-valuenow', '108');
        expect((await name.boundingBox())!.width).toBe(before + 20);
        expect(await page.locator('.viewport').evaluate(el => el.clientWidth === el.querySelector('table')!.offsetWidth)).toBe(true);
    });

    test('hiding and restoring columns fills the viewport without saving the expanded name', async ({ page }) => {
        await page.setViewportSize({ width: 1280, height: 700 });
        const name = page.getByRole('separator', { name: 'Name: Breite' });
        await expect(name).toHaveAttribute('aria-valuenow', '280');
        await name.press('ArrowRight');
        await expect(name).toHaveAttribute('aria-valuenow', '290');
        await page.getByRole('button', { name: 'Spalten', exact: true }).click();
        const options = page.getByRole('group', { name: 'Spalten' }).locator('li:nth-child(-n+8) input:enabled');
        for (const option of await options.all()) await option.uncheck();
        const available = await page.locator('.viewport').evaluate(el => el.clientWidth);
        await expect(name).toHaveAttribute('aria-valuenow', String(available - 48));
        await options.first().check();
        await expect(name).toHaveAttribute('aria-valuenow', String(available - 48 - 128));
        expect(await page.evaluate(() => JSON.parse(localStorage.getItem('trailTableLayout:guest')!).columns[0].width)).toBe(290);
        for (const option of await options.all()) await option.check();
        await expect(name).toHaveAttribute('aria-valuenow', '290');
    });

    test('cancels a resize and synchronizes the scrollbar at the right edge', async ({ page }) => {
        const viewport = page.locator('.viewport');
        // Leave room to drag past the table edge without leaving the browser window.
        await page.setViewportSize({ width: 900, height: 700 });
        await page.locator('.frame').evaluate(el => el.style.maxWidth = '502px');
        await expect(page.getByRole('separator').first()).toHaveAttribute('aria-valuenow', '225');
        await viewport.evaluate(el => el.scrollLeft = el.scrollWidth);
        const last = page.getByRole('separator').last();
        const grip = (await last.boundingBox())!;
        const start = await viewport.evaluate(el => el.scrollLeft);
        await page.mouse.move(grip.x + 5, grip.y + 10);
        await page.mouse.down();
        await page.mouse.move(grip.x + 36, grip.y + 10);
        await expect(last).toHaveAttribute('aria-valuenow', '171');
        await expect(last).toBeInViewport({ ratio: 0.9 });
        await page.mouse.move(grip.x - 19, grip.y + 10);
        await expect(last).toHaveAttribute('aria-valuenow', '116');
        await page.keyboard.press('Escape');
        await page.mouse.up();
        await expect(last).toHaveAttribute('aria-valuenow', '140');
        await expect.poll(() => viewport.evaluate(el => el.scrollLeft)).toBe(start);
        await expect(last).toBeInViewport({ ratio: 0.9 });
        await page.mouse.move(grip.x + 5, grip.y + 10);
        await page.mouse.down();
        await page.mouse.move(grip.x - 19, grip.y + 10);
        await expect(last).toHaveAttribute('aria-valuenow', '116');
        await page.mouse.up();
        await expect.poll(() => page.locator('.bar').evaluate(el => el.scrollLeft)).toBe(await viewport.evaluate(el => el.scrollLeft));
        const next = (await last.boundingBox())!;
        await page.mouse.move(next.x + 5, next.y + 10);
        await page.mouse.down();
        await page.mouse.move(next.x + 12, next.y + 10);
        await expect(last).toHaveAttribute('aria-valuenow', '123');
        await page.keyboard.press('Escape');
        await page.mouse.up();
        await expect(last).toHaveAttribute('aria-valuenow', '116');
        expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
    });

    test('header hover reveals only inner dividers until the last handle is targeted', async ({ page }) => {
        const handles = page.getByRole('separator');
        const opacity = () => handles.evaluateAll(nodes => nodes.map(node => getComputedStyle(node, '::after').opacity));
        await page.mouse.move(1, 1);
        expect(await opacity()).toEqual(Array(8).fill('0'));
        await page.locator('thead th').nth(1).hover();
        expect(await opacity()).toEqual([...Array(7).fill('1'), '0']);
        await handles.last().hover();
        await expect.poll(async () => (await opacity()).at(-1)).toBe('1');
        await page.mouse.move(1, 1);
        await handles.last().press('ArrowLeft');
        await expect.poll(async () => (await opacity()).at(-1)).toBe('1');
    });

    test('keyboard resizing keeps the active divider reachable on a narrow screen', async ({ page }) => {
        const last = page.getByRole('separator').last();
        await last.press('ArrowRight');
        await expect(last).toBeInViewport({ ratio: 0.9 });
        await page.keyboard.press('Shift+Tab');
        await page.keyboard.press('Shift+Tab');
        const previous = page.getByRole('separator').nth(6);
        await expect(previous).toBeFocused();
        await expect.poll(() => previous.evaluate(el => {
            const box = el.getBoundingClientRect();
            return document.elementFromPoint(box.left + 5, box.top + 10) === el;
        })).toBe(true);
    });

    test.describe('touch', () => {
        test.use({ hasTouch: true });
        test('full locations and tags open without following the row link', async ({ page }) => {
            await page.getByRole('button', { name: 'Spalten', exact: true }).tap();
            const menu = page.locator('.column-menu');
            for (const name of ['Standort', 'Tags']) await menu.getByRole('checkbox', { name, exact: true }).tap();
            await page.getByRole('button', { name: 'Spalten', exact: true }).tap();
            const row = page.locator('tbody tr').first();
            for (const [label, value] of [['Standort', 'Garmisch-Partenkirchen '.repeat(12).trim()], ['Tags', 'Schnee']]) {
                const button = row.getByRole('button', { name: new RegExp(`^${label}:`) });
                await button.evaluate(el => el.scrollIntoView({ inline: 'start', block: 'center' }));
                await button.tap({ position: { x: 15, y: 10 } });
                const detail = page.locator('[popover]:popover-open');
                await expect(detail).toContainText(value);
                await expect(detail).toBeInViewport({ ratio: .99 });
                await detail.getByRole('button', { name: 'Schließen' }).tap();
                await expect(detail).toHaveCount(0);
            }
            expect(await page.evaluate(() => (window as any).fixture.navigation)).toEqual([]);
            await expect(row.locator('input')).not.toBeChecked();
        });

        for (const height of [260, 700]) test(`holding a column at the scroll edge moves to the last row and back at ${height}px`, async ({ page, browserName }) => {
            test.skip(browserName !== 'chromium', 'Touch drag synthesis uses Chromium DevTools');
            await page.setViewportSize({ width: 480, height });
            await page.getByRole('button', { name: 'Spalten', exact: true }).tap();
            const menu = page.locator('.column-menu');
            const box = (await (height === 260 ? menu : menu.locator('ol')).boundingBox())!;
            const handle = menu.getByRole('button', { name: /^Distanz:/ });
            const client = await page.context().newCDPSession(page);
            for (const down of [true, false]) {
                await handle.scrollIntoViewIfNeeded();
                const grip = (await handle.boundingBox())!;
                const x = grip.x + grip.width / 2;
                await client.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y: grip.y + grip.height / 2 }] });
                await client.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x, y: box.y + (down ? box.height - 5 : 5) }] });
                await expect(menu.locator(down ? 'li:last-child.after' : 'li:nth-child(2).before')).toBeInViewport({ ratio: .99 });
                await client.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
                await expect(page.locator('th').nth(down ? 8 : 2)).toHaveText('Distanz');
            }
        });

        test('the inline columns button opens a menu with touch drag handles', async ({ page, browserName }) => {
            test.skip(browserName !== 'chromium', 'Touch drag synthesis uses Chromium DevTools');
            const trigger = page.getByRole('button', { name: 'Spalten', exact: true });
            const heading = (await page.locator('.search-heading').boundingBox())!;
            const icon = (await trigger.boundingBox())!;
            expect(icon.y).toBeGreaterThanOrEqual(heading.y);
            expect(icon.y + icon.height).toBeLessThanOrEqual(heading.y + heading.height);
            expect(await trigger.innerText()).toBe('');
            await trigger.tap();
            const handles = page.locator('.column-menu .grip');
            const first = (await handles.first().boundingBox())!;
            const second = (await handles.nth(1).boundingBox())!;
            const client = await page.context().newCDPSession(page);
            const x = first.x + first.width / 2;
            await client.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y: first.y + 10 }] });
            await client.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x, y: second.y + 10 }] });
            await client.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
            await expect(page.locator('th').nth(2)).toHaveText('Dauer');
            await expect(handles.first()).toBeVisible();
        });

        test('columns menu fits a small screen and can reduce the table to pinned cells', async ({ page }) => {
            await page.setViewportSize({ width: 320, height: 480 });
            await page.getByRole('button', { name: 'Spalten', exact: true }).tap();
            const panel = page.getByRole('group', { name: 'Spalten' });
            await expect(panel).toBeInViewport({ ratio: .99 });
            await expect(panel.locator('.fa-arrow-up, .fa-arrow-down')).toHaveCount(0);
            for (const checkbox of await panel.locator('li:nth-child(-n+8) input:enabled').all()) await checkbox.tap();
            await expect(page.locator('th')).toHaveCount(2);
            await expect(page.locator('tbody tr:first-child td')).toHaveCount(2);
            await expect(page.getByRole('separator')).toHaveCount(1);
            await panel.getByRole('button', { name: 'Alle Spalten an Inhalt anpassen' }).tap();
            await expect(page.locator('th')).toHaveCount(2);
            await expect(panel).toBeVisible();
            await page.getByRole('button', { name: 'Spalten', exact: true }).tap();
            await expect(panel).toBeHidden();
        });

        test('the visible sort arrow belongs to the sort button, not the grip', async ({ page }) => {
            const arrow = page.locator('th[aria-sort] .fa-arrow-up');
            await arrow.evaluate(el => el.scrollIntoView({ inline: 'end', block: 'nearest' }));
            expect(await arrow.evaluate(el => {
                const r = el.getBoundingClientRect();
                return document.elementFromPoint(r.right - 1, r.top + r.height / 2)?.closest('button') === el.closest('button');
            })).toBe(true);
            await arrow.tap();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.length)).toBe(2);
            expect(await page.evaluate(() => localStorage.getItem('trailTableLayout:guest'))).toBeNull();
        });

        test('two short touch drags preserve both manual adjustments', async ({ page, browserName }) => {
            test.skip(browserName !== 'chromium', 'Touch drag synthesis uses Chromium DevTools');
            const client = await page.context().newCDPSession(page);
            const grip = page.getByRole('separator', { name: 'Distanz: Breite' });
            for (const width of [133, 138]) {
                const box = (await grip.boundingBox())!;
                const x = box.x + box.width / 2, y = box.y + box.height / 2;
                await client.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
                await client.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: x + 5, y }] });
                await client.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
                await expect(grip).toHaveAttribute('aria-valuenow', String(width));
            }
            expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
        });

        test('tap fits the column without invoking the sort button', async ({ page }) => {
            const distance = page.getByRole('separator', { name: 'Distanz: Breite' });
            if (await page.evaluate(() => matchMedia('(hover: none)').matches)) {
                expect(await distance.evaluate(el => getComputedStyle(el, '::after').opacity)).toBe('1');
                expect(await page.getByRole('separator').last().evaluate(el => getComputedStyle(el, '::after').opacity)).toBe('0');
            }
            await distance.tap();
            await expect(distance).not.toHaveAttribute('aria-valuenow', '128');
            expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
        });
    });
});
