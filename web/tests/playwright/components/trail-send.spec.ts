import { expect, test } from "@playwright/test";
import { buildTrailModalFixture, mountTrailModalFixture } from "./trail-modal-fixture";

let bundle: string;
const outcome = {
    status: "partial",
    route: { status: "transferred" },
    remoteResource: { id: "remote", url: "https://example.com/routes/remote" },
    waypointResults: [{ id: "water", status: "not_transferred", reason: "provider_request_rejected" }],
    waypointCounts: { requested: 1, transferred: 0, skipped: 1, unknown: 0 },
    warnings: ["waypoint_icon_generic"],
};

test.beforeAll(async () => {
    bundle = await buildTrailModalFixture(false, `
        <script>
            import Send from '#lib/components/trail/trail_send_modal.svelte';
            let modal;
            const trail = { id: 'trail', name: 'Trail', expand: { waypoints_via_trail: [{ id: 'water', name: 'Water stop' }] } };
        </script>
        <button data-testid="open" onclick={() => modal.openModal()}>Open</button>
        <Send {trail} share="shared" bind:this={modal} />
    `);
});

test.beforeEach(async ({ page }) => {
    await mountTrailModalFixture(page, bundle);
    await page.route("**/api/v1/plugin-system/plugins", (route) => route.fulfill({ json: { items: [
        { id: "device", name: "Test Device", status: "available", send: { protocol: "v2", waypoints: true },
            capabilities: ["prepare_trail_send.v1", "prepare_trail_send.v2"], manifest: { auth: {}, metadata: {} } },
        { id: "legacy", name: "Legacy Device", status: "available",
            capabilities: ["prepare_trail_send.v1"], manifest: { auth: {}, metadata: {} } },
    ] } }));
    await page.route((url) => url.pathname === "/api/v1/plugin-instance", (route) => route.fulfill({ json: { items: [
        { plugin_id: "device", enabled: true }, { plugin_id: "legacy", enabled: true },
    ] } }));
});

test("defaults to v2 route only, and only the declaring provider has a waypoint option", async ({ page }) => {
    const writes: unknown[] = [];
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        writes.push(route.request().postDataJSON());
        return route.fulfill({ json: { ok: true, result: {
            status: "complete", route: { status: "transferred" }, waypointResults: null,
            waypointCounts: { requested: 0, transferred: 0, skipped: 0, unknown: 0 },
        } } });
    });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    await expect(dialog.getByRole("button", { name: /Legacy Device/ })).toBeVisible();
    await expect(dialog.getByRole("checkbox")).toHaveCount(1);
    await expect(dialog.getByRole("checkbox", { name: "trail-send-include-waypoints" })).not.toBeChecked();
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog).toContainText("trail-send-result-complete");
    expect(writes).toEqual([{ pluginId: "device", trailId: "trail", share: "shared", protocol: "v2", includeWaypoints: false }]);
});

test("keeps a partial opted-in result on reopen without a duplicate send action", async ({ page }) => {
    const writes: unknown[] = [];
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        writes.push(route.request().postDataJSON());
        return route.fulfill({ json: { ok: false, result: outcome } });
    });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    await dialog.getByRole("checkbox", { name: "trail-send-include-waypoints" }).check();
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog).toContainText("trail-send-result-partial");
    await expect(dialog).toContainText("Water stop");
    await expect(dialog).not.toContainText("provider_request_rejected");
    await expect(dialog).toContainText("trail-send-check-destination");
    await expect(dialog.getByRole("link")).toHaveAttribute("href", "https://example.com/routes/remote");
    await dialog.getByRole("button", { name: "close", exact: true }).click();
    await page.getByTestId("open").click();
    await expect(dialog).toContainText("trail-send-result-partial");
    await expect(dialog.getByRole("button", { name: /^Test Device|trail-send-back/ })).toHaveCount(0);
    expect(writes).toEqual([{ pluginId: "device", trailId: "trail", share: "shared", protocol: "v2", includeWaypoints: true }]);
});

test("shows a lost response as unknown and does not retry", async ({ page }) => {
    let calls = 0;
    await page.route("**/api/v1/plugin-system/trail-send", (route) => { calls++; return route.abort("failed"); });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog).toContainText("trail-send-result-unknown");
    await expect(dialog).toContainText("trail-send-check-destination");
    await expect(dialog.getByRole("button", { name: /^Test Device|trail-send-back/ })).toHaveCount(0);
    expect(calls).toBe(1);
});

test("explains an exact busy rejection without resending", async ({ page }) => {
    let calls = 0;
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        calls++;
        return route.fulfill({ status: 409, json: { data: { operation: { code: "plugin_instance_busy" } } } });
    });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog).toContainText("trail-send-warning-busy");
    await expect(dialog).not.toContainText("trail-send-check-destination");
    await dialog.getByRole("button", { name: "trail-send-back" }).click();
    await expect(dialog.getByRole("checkbox")).not.toBeChecked();
    expect(calls).toBe(1);
});
