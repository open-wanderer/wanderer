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
        await page.locator('main').evaluate(el => el.style.maxWidth = '320px');
        await expect.poll(() => bar.evaluate(el => el.scrollWidth)).toBe(await viewport.evaluate(el => el.scrollWidth));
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
});
