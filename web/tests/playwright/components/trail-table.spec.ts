import { expect, test } from '@playwright/test';
import { buildTrailResultControlsFixture, mountTrailResultControlsFixture } from './trail-result-controls-fixture';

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
        const header = page.locator('thead');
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
        await expect(page.locator('.bar, .slider').last()).toBeInViewport();
        expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
        expect(await page.locator('table').evaluate(table => [...table.querySelectorAll('th')].every((cell, i) =>
            Math.abs(cell.getBoundingClientRect().left - table.querySelectorAll('tbody tr:first-child td')[i].getBoundingClientRect().left) < 1))).toBe(true);
        await bar.evaluate(el => el.scrollLeft = 70);
        await expect.poll(() => viewport.evaluate(el => el.scrollLeft)).toBe(70);
        await more.evaluate(el => el.scrollIntoView({ block: 'center' }));
        const scroll = await page.evaluate(() => window.scrollY);
        const track = (await page.locator('.bar, .slider').last().boundingBox())!;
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
        await page.evaluate(() => window.scrollTo(0, document.body.scrollHeight));
        await expect(header).not.toBeInViewport();
        expect(requests).toHaveLength(2);
        expect(errors).toEqual([]);
    });
}
