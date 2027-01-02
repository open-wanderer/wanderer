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
    await expect(page.locator('th:visible')).toHaveCount(7);
    await expect(page.locator('tbody tr:first-child td:visible')).toHaveCount(7);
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
                created: '2026-03-01', date: '2026-04-04', author: 'tester',
                expand: { author: actor, trail_share_via_trail: [15, 47].includes(id)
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
        await page.getByRole('button', { name: /^Ansicht:/ }).click();
        await page.getByText('Alle Spalten an Inhalt anpassen').click();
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
        await page.getByRole('button', { name: /^Ansicht:/ }).click();
        await page.getByText('Spaltenbreiten zurücksetzen').click();
        expect((await widths()).slice(1, 4)).toEqual([280, 128, 128]);
        await page.getByRole('button', { name: 'Distanz', exact: true }).press('Enter');
        await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.at(-1).body.filter.sort)).toBe('distance');
    });

    test('restores a manual width after remount and clamps only the visible name on mobile', async ({ page }) => {
        await page.setViewportSize({ width: 1280, height: 700 });
        const name = page.getByRole('separator', { name: 'Name: Breite' });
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
