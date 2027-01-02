import { expect, test } from '@playwright/test';
import { buildListsPageFixture, mountListsPageFixture } from './lists-page-fixture';

for (const dev of [true, false]) {
    test.describe(`list page in ${dev ? 'development' : 'production'}`, () => {
        let bundle: string;
        test.beforeAll(async () => { bundle = await buildListsPageFixture(dev); });
        test.beforeEach(({ page }) => { page.on("pageerror", error => { throw error; }); });

        test("loads more lists on a phone and allows retry after a failed page", async ({ page }) => {
            await page.setViewportSize({ width: 390, height: 844 });
            await mountListsPageFixture(page, bundle);
            const more = page.locator(".load-more-button");
            await more.click();
            await expect(more).toBeDisabled();
            await page.evaluate(() => (window as any).fixture.requests[0].reject(new Error("offline")));
            await expect(more).toHaveText("trail-search-retry");
            await expect(page.getByTestId("list-card")).toHaveCount(30);
            await more.click();
            await page.evaluate(() => (window as any).fixture.requests[1].resolve({
                items: [{ id: "more", name: "More lists" }],
                hits: [{ id: "more" }], page: 2, totalPages: 2,
            }));
            await expect(page.getByTestId("list-card")).toHaveCount(31);
            await expect(more).toHaveCount(0);
        });

        test("opens long mobile details at the top and restores the previous card", async ({ page }) => {
            await page.setViewportSize({ width: 390, height: 844 });
            await mountListsPageFixture(page, bundle);
            await page.addStyleTag({ content: '[data-testid=list-panel]{height:3000px}' });
            const last = page.getByText("Initial list 29", { exact: true });
            await last.click();
            await expect(page.getByText("Back to overview")).toBeInViewport();
            await page.getByText("Back to overview").click();
            await expect(last).toBeInViewport();
        });

        test("opens a direct list with a preview and loads details only on a map click", async ({ page }) => {
            await page.addInitScript(() => {
                (window as any).realMap = true;
                (window as any).detailTrails = [
                    { id: "trail", polyline: "???_ibE", expand: { author: { preferred_username: "tester" } } },
                ];
            });
            await mountListsPageFixture(page, bundle, true);
            const count = () => page.evaluate(() => {
                const map = (window as any).fixture.map;
                return map.loaded() && !map.isMoving() ? map.queryRenderedFeatures(map.project([0.5, 0])).length : -1;
            });
            await expect.poll(count).toBeGreaterThan(0);
            expect(await page.evaluate(() => (window as any).fixture.trailLoads ?? 0)).toBe(0);
            await page.locator("canvas.maplibregl-canvas").click();
            await expect(page.getByText("Back to list")).toBeVisible();
            await expect.poll(count).toBe(0);
            await page.getByText("Back to list").click();
            await expect.poll(count).toBeGreaterThan(0);
            expect(await page.evaluate(() => (window as any).fixture.trailLoads)).toBe(1);
            await page.evaluate(() => (window as any).missingRoute = true);
            await page.locator("canvas.maplibregl-canvas").click();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.trailLoads)).toBe(2);
            await expect(page.getByText("Back to list")).toBeHidden();
            await expect.poll(count).toBeGreaterThan(0);
        });

        test("expands clusters before selecting overlapping lists and keeps card colors", async ({ page }) => {
            await page.emulateMedia({ reducedMotion: "reduce" });
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await page.evaluate(() => (window as any).fixture.previews[0].resolve({
                bounds: [8, 47, 8, 47], trails: [], mappedListIds: ["initial-0", "initial-1"],
                clusters: [{ lon: 8, lat: 47, count: 2, expansionZoom: 17 }], clusterZoom: 14,
            }));
            const count = (layer: string) => page.evaluate(layer => {
                const m = (window as any).fixture.map;
                return m.loaded() && m.getLayer(layer) ? m.queryRenderedFeatures(undefined, { layers: [layer] }).length : 0;
            }, layer);
            await expect.poll(() => count("list-overview-clusters")).toBeGreaterThan(0);
            await expect.poll(() => count("list-overview-clusters-count")).toBeGreaterThan(0);
            const color = () => page.locator(".list-list-item").first().evaluate(el => el.style.getPropertyValue("--list-color"));
            const before = await color();
            expect(before).toBeTruthy();
            const canvas = page.locator("canvas.maplibregl-canvas");
            await canvas.click();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews[1]?.view.zoom)).toBeCloseTo(17);
            expect(await page.evaluate(() => (window as any).fixture.opened)).toEqual([]);
            await page.evaluate(() => (window as any).fixture.previews[1].resolve({
                trails: [0, 1].map(i => ({ id: `t${i}`, lon: 8, lat: 47, listIds: [`initial-${i}`] })),
            }));
            await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
            await page.evaluate(() => {
                const f = (window as any).fixture;
                f.requests[0].resolve({ items: f.items, page: 1, totalPages: 1 });
            });
            await expect.poll(() => count("list-overview-markers")).toBeGreaterThan(0);
            expect(await color()).toBe(before);
            await canvas.click();
            await expect(page.locator("#list-map-chooser")).toBeVisible();
        });

        test("refines short routes after fitting the list, but never on the overview", async ({ page }) => {
            await page.addInitScript(() => {
                (window as any).realMap = true;
                (window as any).detailTrails = [{
                    id: "route", gpx: "short.gpx", lon: 8, lat: 47, min_lon: 8, max_lon: 8.001,
                    min_lat: 47, max_lat: 47, bounding_box_diagonal: 76,
                }];
            });
            await mountListsPageFixture(page, bundle);
            await page.evaluate(() => (window as any).fixture.previews[0].resolve({
                trails: [{ id: "route", listIds: ["initial-0"], lat: 47, lon: 8 }], omittedLists: false,
            }));
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.queryRenderedFeatures().length)).toBeGreaterThan(0);
            const loads = () => page.evaluate(() => (window as any).fixture.tracks ?? []);
            expect(await loads()).toEqual([]);
            await page.getByText("Initial list 0", { exact: true }).click();
            const kind = () => page.evaluate(() => {
                const map = (window as any).fixture.map;
                return map.loaded() && !map.isMoving() && map.queryRenderedFeatures()[0]?.layer.type;
            });
            await expect.poll(kind).toBe("line");
            expect(await loads()).toEqual(["route"]);
            expect(await page.evaluate(() => (window as any).fixture.map.getZoom())).toBe(16);
            await page.evaluate(() => (window as any).fixture.map.jumpTo({ zoom: 10 }));
            await expect.poll(kind).toBe("circle");
            await page.evaluate(() => (window as any).fixture.map.jumpTo({ zoom: 16 }));
            await expect.poll(kind).toBe("line");
            expect(await loads()).toEqual(["route"]);
            await page.getByText("Back to overview").click();
            await expect.poll(kind).toBe("circle");
        });

        test("highlights and selects a fallback marker after opening a list card", async ({ page }) => {
            await page.addInitScript(() => {
                (window as any).realMap = true;
                (window as any).detailTrails = [
                    { id: "missing" },
                    { id: "trail", lon: 8, lat: 47, expand: { author: { preferred_username: "tester" } } },
                ];
            });
            await mountListsPageFixture(page, bundle);
            await page.getByText("Initial list 0", { exact: true }).click();
            await expect.poll(() => page.evaluate(() => {
                const map = (window as any).fixture.map;
                return map.loaded() && !map.isMoving() && map.queryRenderedFeatures().length > 0;
            })).toBe(true);
            const canvas = page.locator("canvas.maplibregl-canvas");
            await page.evaluate(() => {
                const f = (window as any).fixture;
                f.previewEvents = 0;
                f.map.on("sourcedata", (event: { sourceId: string }) => {
                    if (event.sourceId === "list-overview") f.previewEvents++;
                });
            });
            await canvas.hover();
            await expect.poll(() => page.evaluate(() => {
                const map = (window as any).fixture.map;
                return map.queryRenderedFeatures()[0]?.layer.paint["circle-radius"];
            })).toBe(10);
            expect(await page.evaluate(() => (window as any).fixture.previewEvents)).toBe(0);
            await page.evaluate(() => {
                const map = (window as any).fixture.map;
                map.setStyle({ version: 8, sources: {}, layers: [] }, { diff: false });
            });
            await expect.poll(() => page.evaluate(() => {
                const map = (window as any).fixture.map;
                return map.loaded() && map.queryRenderedFeatures()[0]?.state.highlight;
            })).toBe(true);
            await canvas.click();
            await expect(page.getByText("Back to list")).toBeVisible();
        });

        test("ignores a late trail after returning to the overview and opening another list", async ({ page }) => {
            await page.addInitScript(() => (window as any).delayTrail = true);
            await mountListsPageFixture(page, bundle);
            await page.getByText("Initial list 0", { exact: true }).click();
            await page.getByText("Open trail").click();
            await page.getByText("Back to overview").click();
            await page.getByText("Initial list 1", { exact: true }).click();
            await page.evaluate(() => (window as any).fixture.finishTrail());
            await expect(page.getByTestId("list-panel")).toBeVisible();
            await expect(page.getByText("Back to list")).toHaveCount(0);
        });

        test("retains results when returning after searching from a direct link", async ({ page }) => {
            await mountListsPageFixture(page, bundle, true);
            await page.evaluate(() => {
                const fixture = (window as any).fixture;
                fixture.apply({ q: "Found" });
                fixture.requests[0].resolve({
                    items: [{ id: "one", name: "Found", expand: { author: { preferred_username: "tester" } } }],
                    page: 1, totalPages: 1,
                });
            });
            await page.getByText("Found").click();
            await page.getByText("Back to overview").click();
            await expect(page.getByText("Found")).toBeVisible();
            expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
        });

        test("respects geolocation while waiting for the preview", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.loaded())).toBe(true);
            await page.evaluate(() => {
                const { map, previews } = (window as any).fixture;
                // GeolocateControl tags camera changes without an originalEvent.
                map.jumpTo({ center: [8, 47], zoom: 12 }, { geolocateSource: true });
                previews[0].resolve({ omittedLists: false, trails: [{ id: "t", listIds: ["initial-0"], lat: 35, lon: 139 }] });
            });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews[1]?.viewport.northEast.lng)).toBeGreaterThan(8);
            expect(await page.evaluate(() => (window as any).fixture.previews[0].signal.aborted)).toBe(true);
            expect(await page.evaluate(() => (window as any).fixture.map.getCenter().lng)).toBeCloseTo(8);
        });

        test("retains a page on refresh failure and clears its warning after recovery", async ({ page }) => {
            await page.addInitScript(() => {
                (window as any).realMap = true;
                (window as any).remoteList = true;
            });
            await mountListsPageFixture(page, bundle);
            const resolve = (index: number) => page.evaluate(i => (window as any).fixture.previews[i].resolve({
                omittedLists: false, trails: [{ id: "t", listIds: ["initial-1"], lat: 47, lon: 8 }],
            }), index);
            const count = () => page.evaluate(() => (window as any).fixture.map.queryRenderedFeatures().length);
            const refresh = async (index: number) => {
                await page.getByText("Initial list 0", { exact: true }).click();
                await expect.poll(count).toBe(0);
                await page.getByText("Back to overview").click();
                await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(index + 1);
            };
            await resolve(0);
            await expect.poll(count).toBeGreaterThan(0);
            await refresh(1);
            await page.evaluate(() => (window as any).fixture.previews[1].reject(new Error("offline")));
            await expect(page.getByRole("status")).toBeVisible();
            await expect.poll(count).toBeGreaterThan(0);
            await refresh(2);
            await resolve(2);
            await expect.poll(count).toBeGreaterThan(0);
            await expect(page.getByRole("status")).toHaveCount(0);
        });

        test("ignores an older failed preview after a successful retry", async ({ page }) => {
            await mountListsPageFixture(page, bundle);
            await page.evaluate(() => (window as any).fixture.previews[0].reject(new Error("offline")));
            const retry = page.getByText("trail-search-retry");
            await retry.click();
            await retry.click();
            await page.evaluate(() => {
                const { previews } = (window as any).fixture;
                previews[2].resolve({ trails: [], omittedLists: false });
                previews[1].reject(new Error("late"));
            });
            await expect(page.getByRole("status")).toHaveCount(0);
        });

        test("combines a marker and line on a real map and opens just one list", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await page.evaluate(() => (window as any).fixture.previews[0].resolve({
                bounds: [0, 0, 1, 0],
                omittedLists: false, trails: [
                    { id: "a", listIds: ["initial-0"], lat: 0, lon: 0, polyline: "???_ibE" },
                    // Both IDs prefer the same palette entry.
                    { id: "b", listIds: ["initial-17"], lat: 0, lon: 0.5 },
                ],
            }));
            await expect.poll(() => page.evaluate(() => {
                const map = (window as any).fixture.map;
                return map.loaded() ? map.queryRenderedFeatures(map.project([0.5, 0])).length : 0;
            })).toBeGreaterThanOrEqual(2);
            const colors = await page.evaluate(() => {
                const map = (window as any).fixture.map;
                const hits = map.queryRenderedFeatures(map.project([0.5, 0]));
                return ["a", "b"].map(id => hits.find((f: any) => f.properties.id === id).properties.color);
            });
            expect(colors[0]).not.toBe(colors[1]);
            const stripes = await page.locator(".list-list-item").evaluateAll(items =>
                [0, 17, 1].map(i => getComputedStyle(items[i]).getPropertyValue("--list-color").trim()));
            expect(stripes).toEqual([...colors, ""]);
            const canvas = page.locator("canvas.maplibregl-canvas");
            await canvas.click({ button: "right" });
            await expect(page.getByRole("dialog")).toHaveCount(0);
            await canvas.click();
            await expect(page.getByRole("dialog").getByRole("button", { name: /Initial list/ })).toHaveCount(2);
            await page.keyboard.press("Escape");
            await canvas.click();
            await page.getByRole("button", { name: /Initial list 17 / }).click();
            await expect(page.getByTestId("list-panel")).toBeVisible();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.queryRenderedFeatures().length)).toBe(0);
            await page.getByText("Back to overview").click();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.queryRenderedFeatures().length)).toBeGreaterThanOrEqual(2);
            await canvas.click();
            await expect(page.getByRole("dialog")).toBeVisible();
            expect(await page.evaluate(() => (window as any).fixture.opened)).toEqual(["initial-17"]);
        });

        test("keeps the user's viewport while resolving a pending preview and loading more", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.loaded())).toBe(true);
            const canvas = page.locator("canvas.maplibregl-canvas");
            const box = (await canvas.boundingBox())!;
            await page.mouse.move(box.x + 120, box.y + 120);
            await page.mouse.down();
            await page.mouse.move(box.x + 220, box.y + 120, { steps: 5 });
            await page.mouse.up();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.isMoving())).toBe(false);
            const center = await page.evaluate(() => {
                const { map, previews } = (window as any).fixture;
                previews[0].resolve({ omittedLists: false, trails: [{ id: "a", listIds: ["initial-0"], lat: 47, lon: 8 }] });
                return map.getCenter().toArray();
            });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(2);
            await page.evaluate(() => (window as any).fixture.previews[1].resolve({
                omittedLists: true, trails: [{ id: "b", listIds: ["more"], lat: 35, lon: 139 }],
            }));
            await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.length)).toBe(1);
            await page.evaluate(() => (window as any).fixture.requests[0].resolve({
                items: (window as any).fixture.items, page: 1, totalPages: 2,
            }));
            await expect(page.getByRole("status")).toBeVisible();
            await page.locator('#list-container').evaluate(element => { element.scrollTop = element.scrollHeight; });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.length)).toBe(2);
            await page.evaluate(() => (window as any).fixture.requests[1].resolve({
                items: [{ id: 'more', name: 'More' }], page: 2, totalPages: 2,
            }));
            await expect(page.getByTestId("list-card")).toHaveCount(31);
            expect(await page.evaluate(() => (window as any).fixture.previews.length)).toBe(2);
            expect(await page.evaluate(() => (window as any).fixture.map.getCenter().toArray())).toEqual(center);
        });

        test("keeps loaded cards and scroll after refreshing remote memberships", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.loaded())).toBe(true);
            await page.evaluate(() => {
                const f = (window as any).fixture;
                f.map.jumpTo({ center: [8, 47], zoom: 9 }, { geolocateSource: true });
                f.remote = { id: "last", name: "Remote", iri: "https://remote.example/list/last",
                    expand: { author: { preferred_username: "tester" } } };
                f.hits = [...f.items, f.remote];
            });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(2);
            await page.evaluate(() => {
                const f = (window as any).fixture;
                f.previews[1].resolve({ trails: [], hits: f.hits });
            });
            await page.evaluate(() => {
                const f = (window as any).fixture;
                f.requests[0].resolve({ items: f.items, page: 1, totalPages: 2 });
            });
            await page.locator("#list-container").evaluate(el => el.scrollTop = el.scrollHeight);
            await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.length)).toBe(2);
            await page.evaluate(() => {
                const f = (window as any).fixture;
                f.requests[1].resolve({ items: [f.remote], page: 2, totalPages: 2 });
            });
            await page.getByText("Remote", { exact: true }).click();
            await page.getByText("Back to overview").click();
            await page.evaluate(() => {
                const f = (window as any).fixture;
                f.previews[2].resolve({ trails: [], hits: f.hits, omittedLists: true });
            });
            await expect(page.getByRole("status")).toBeVisible();
            await expect(page.getByText("Remote", { exact: true })).toBeInViewport();
            expect(await page.evaluate(() => (window as any).fixture.requests.length)).toBe(2);
        });

        test("prioritizes a marker click over an in-flight viewport search", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await page.evaluate(() => (window as any).fixture.previews[0].resolve({
                trails: [{ id: "route", listIds: ["initial-0"], lat: 47, lon: 8 }], omittedLists: false,
            }));
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.queryRenderedFeatures().length)).toBe(1);
            await page.evaluate(() => (window as any).fixture.map.zoomTo(12, { duration: 0 }));
            await expect(page.locator(".list-results")).toHaveAttribute("aria-busy", "true");
            await page.locator("canvas.maplibregl-canvas").click();
            await expect(page.getByTestId("list-panel")).toBeVisible();
            expect(await page.evaluate(() => (window as any).fixture.previews[1].signal.aborted)).toBe(true);
            await page.getByText("Back to overview").click();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(3);
        });

        test("updates an active area when the viewport changed in a detail view", async ({ page }) => {
            await page.setViewportSize({ width: 1280, height: 800 });
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.loaded())).toBe(true);
            await page.evaluate(() => (window as any).fixture.map.jumpTo({ center: [8, 47], zoom: 9 }, { geolocateSource: true }));
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(2);
            await page.evaluate(() => (window as any).fixture.previews[1].resolve({ trails: [] }));
            await page.evaluate(() => {
                const f = (window as any).fixture;
                f.requests[0].resolve({ items: f.items, page: 1, totalPages: 1 });
            });
            await expect(page.locator(".list-results")).toHaveAttribute("aria-busy", "false");
            await page.getByText("Initial list 2", { exact: true }).click();
            await expect(page.getByTestId("list-panel")).toBeVisible();
            await page.setViewportSize({ width: 390, height: 844 });
            await page.evaluate(() => (window as any).fixture.map.resize());
            await page.getByText("Back to overview").click();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(3);
            const areas = await page.evaluate(() => (window as any).fixture.previews.slice(1).map((p: any) => p.viewport));
            expect(areas[1].northEast.lng).toBeLessThan(areas[0].northEast.lng);
        });

        test("repeats a stale ranking once if its first page disappeared", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.loaded())).toBe(true);
            await page.evaluate(() => (window as any).fixture.map.jumpTo({ center: [8, 47], zoom: 9 }, { geolocateSource: true }));
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(2);
            await page.evaluate(() => (window as any).fixture.previews[1].resolve({ trails: [] }));
            await page.evaluate(() => (window as any).fixture.requests[0].resolve({ items: [], incomplete: true }));
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(3);
            await page.evaluate(() => (window as any).fixture.previews[2].resolve({ hits: [{ id: "last" }], trails: [] }));
            await page.evaluate(() => (window as any).fixture.requests[1].resolve({
                items: [{ id: "last", name: "Remaining list" }], page: 1, totalHits: 1, totalPages: 1,
            }));
            await expect(page.getByText("Remaining list")).toBeVisible();
        });

        test("fits all pages once and opens a marker from page two without scrolling", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await page.evaluate(() => {
                const { previews, items } = (window as any).fixture;
                previews[0].resolve({
                    bounds: [8, 35, 139, 47], omittedLists: false,
                    hits: [...items, { id: "last", name: "Tokyo", author_name: "tester" }],
                    trails: [{ id: "z", listIds: ["initial-0"], lat: 47, lon: 8 },
                        { id: "t", listIds: ["last"], lat: 35, lon: 139 }],
                });
            });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.queryRenderedFeatures().length)).toBe(2);
            const position = await page.evaluate(() => {
                const map = (window as any).fixture.map;
                const { x, y } = map.project([139,35]);
                return { x, y };
            });
            await page.locator("canvas.maplibregl-canvas").click({ position });
            await expect(page.getByTestId("list-panel")).toBeVisible();
            expect(await page.evaluate(() => (window as any).fixture.opened)).toEqual(["last"]);
            await page.getByText("Back to overview").click();
            await expect(page.getByTestId("list-card")).toHaveCount(30);
            expect(await page.evaluate(() => (window as any).fixture.previews.length)).toBe(1);
        });

        test("only the latest viewport supplies list IDs and combines with text search", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.loaded())).toBe(true);
            await page.evaluate(() => (window as any).fixture.map.jumpTo({ center: [8, 47], zoom: 10 }, { geolocateSource: true }));
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(2);
            await page.evaluate(() => {
                const { map } = (window as any).fixture;
                map.jumpTo({ center: [100, 30] });
                map.jumpTo({ center: [139, 35] });
            });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(3);
            await page.evaluate(() => {
                const { previews } = (window as any).fixture;
                previews[2].resolve({ hits: [{ id: "tokyo" }], trails: [], omittedLists: false });
                previews[1].resolve({ hits: [{ id: "zurich" }], trails: [], omittedLists: false });
            });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.map((r: any) => r.body.ids))).toEqual([["tokyo"]]);
            await page.evaluate(() => (window as any).fixture.requests[0].resolve({
                items: [{ id: "tokyo", name: "Tokyo" }], page: 1, totalPages: 1,
            }));
            await expect(page.getByText("Tokyo")).toBeVisible();
            await page.evaluate(() => (window as any).fixture.apply({ q: "nothing" }));
            const search = await page.evaluate(() => (window as any).fixture.previews[3]);
            expect(search.filter.q).toBe("nothing");
            expect(search.viewport.southWest.lng).toBeGreaterThan(138);
            await page.evaluate(() => (window as any).fixture.previews[3].resolve({ hits: [], trails: [], omittedLists: false }));
            await page.evaluate(() => (window as any).fixture.requests[1].resolve({ items: [], page: 1, totalPages: 0 }));
            await expect(page.getByText("list-area-empty")).toBeVisible();
        });

        test("pauses a scheduled search while viewing a list and resumes in the saved area", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            await expect.poll(() => page.evaluate(() => (window as any).fixture.map.loaded())).toBe(true);
            await page.evaluate(() => {
                (window as any).fixture.map.jumpTo({ center: [8, 47], zoom: 10 }, { geolocateSource: true });
                document.querySelector<HTMLElement>(".list-list-item")!.click();
            });
            await expect(page.getByTestId("list-panel")).toBeVisible();
            await page.evaluate(() => (window as any).fixture.map.jumpTo({ center: [139, 35] }));
            await page.getByText("Back to overview").click();
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews[1]?.viewport.northEast.lng)).toBeLessThan(9);
            expect(await page.evaluate(() => (window as any).fixture.map.getCenter().lng)).toBeCloseTo(8);
        });

        test("keeps the initial camera on text search and clears the map on empty results", async ({ page }) => {
            await page.addInitScript(() => (window as any).realMap = true);
            await mountListsPageFixture(page, bundle);
            const showPoint = (index: number, lon: number) => page.evaluate(({ index, lon }) => {
                (window as any).fixture.previews[index].resolve({
                    omittedLists: false, trails: [{ id: String(index), listIds: ["initial-0"], lat: 35, lon }],
                });
            }, { index, lon });
            const center = () => page.evaluate(() => (window as any).fixture.map.getCenter().lng);
            await showPoint(0, 8);
            await expect.poll(center).toBeCloseTo(8);
            await page.evaluate(() => {
                const fixture = (window as any).fixture;
                fixture.apply({ q: "Tokyo" });
                fixture.requests[0].resolve({ items: [{ id: "tokyo", name: "Tokyo" }], page: 1, totalPages: 1 });
            });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.previews.length)).toBe(2);
            await showPoint(1, 139);
            await expect.poll(center).toBeCloseTo(8);
            const count = () => page.evaluate(() => (window as any).fixture.map.queryRenderedFeatures().length);
            await expect.poll(count).toBe(0);
            await page.evaluate(() => {
                const fixture = (window as any).fixture;
                fixture.apply({ q: "nothing" });
                fixture.requests[1].resolve({ items: [], page: 1, totalPages: 0 });
            });
            await expect.poll(count).toBe(0);
        });

        test("discards a late preview after a search without results", async ({ page }) => {
            await mountListsPageFixture(page, bundle);
            await page.evaluate(() => (window as any).fixture.apply({ q: "nothing" }));
            await page.evaluate(() => (window as any).fixture.requests[0].resolve({ items: [], page: 1, totalPages: 0 }));
            await expect(page.getByTestId("list-card")).toHaveCount(0);
            expect(await page.evaluate(() => {
                const [preview] = (window as any).fixture.previews;
                preview.resolve({ trails: [], omittedLists: true });
                return preview.signal.aborted;
            })).toBe(true);
            await expect(page.getByRole("status")).toHaveCount(0);
        });

        test('dims only replacing results and leaves incremental loading undimmed', async ({ page }) => {
            await mountListsPageFixture(page, bundle);
            await page.evaluate(() => (window as any).fixture.apply({ q: 'new' }));
            await expect(page.locator('.list-results')).toHaveAttribute('aria-busy', 'true');
            await expect(page.locator('.list-card-results')).toHaveCSS('opacity', '0.55');
            await expect(page.getByTestId('list-card')).toHaveCount(30);
            await expect(page.locator('main')).not.toHaveAttribute('aria-busy');
            await page.evaluate(() => (window as any).fixture.requests[0].resolve({
                items: Array.from({ length: 30 }, (_, i) => ({ id: 'new-' + i, name: 'New list ' + i })), page: 1, totalPages: 3,
            }));
            await expect(page.locator('.list-results')).toHaveAttribute('aria-busy', 'false');
            await expect(page.locator('.list-card-results')).toHaveCSS('opacity', '1');
            await page.locator('#list-container').evaluate(element => { element.scrollTop = element.scrollHeight; });
            await expect.poll(() => page.evaluate(() => (window as any).fixture.requests.length)).toBe(2);
            await expect(page.locator('.list-results')).toHaveAttribute('aria-busy', 'false');
            await expect(page.locator('.list-card-results')).toHaveCSS('opacity', '1');
        });

        test('keeps an opened list fully opaque while search results refresh', async ({ page }) => {
            await mountListsPageFixture(page, bundle, true);
            await page.getByRole('button', { name: 'Open trail' }).click();
            await page.getByRole('button', { name: 'Back to list' }).click();
            await expect(page.locator('.list-results')).toHaveAttribute('aria-busy', 'false');
            await expect(page.locator('.list-list')).toHaveCSS('opacity', '1');
            await expect.poll(() => page.getByTestId('list-panel').evaluate(element => {
                let opacity = 1;
                for (let current: Element | null = element; current; current = current.parentElement) {
                    opacity *= Number(getComputedStyle(current).opacity);
                    if (current.matches('main')) break;
                }
                return opacity;
            })).toBe(1);
        });

        test('keeps the same result height while a fixed-body dialog locks the scrolled page', async ({ page }) => {
            await mountListsPageFixture(page, bundle);
            const height = await page.locator('.list-results').evaluate(element => element.getBoundingClientRect().height);
            await page.evaluate(() => {
                document.body.style.position = 'fixed';
                document.body.style.top = '-300px';
                document.body.style.width = '100%';
                window.dispatchEvent(new Event('resize'));
            });
            await expect.poll(() => page.locator('.list-results').evaluate(element => element.getBoundingClientRect().height)).toBe(height);
        });

        test('keeps result height relative to its document position after scrolling', async ({ page }) => {
            await mountListsPageFixture(page, bundle);
            const height = await page.locator('.list-results').evaluate(element => element.getBoundingClientRect().height);
            await page.evaluate(() => {
                const spacer = document.createElement('div'); spacer.style.height = '1800px'; document.body.append(spacer);
                window.scrollTo(0, 300);
            });
            await expect.poll(() => page.evaluate(() => window.scrollY)).toBe(300);
            await page.evaluate(() => window.dispatchEvent(new Event('resize')));
            await expect.poll(() => page.locator('.list-results').evaluate(element => element.getBoundingClientRect().height)).toBe(height);
        });
    });
}
