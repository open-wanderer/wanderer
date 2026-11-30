import { expect, test } from "@playwright/test";
import { buildTrailModalFixture, mountTrailModalFixture } from "./trail-modal-fixture";

let bundle: string;
const routeOnlyOutcome = {
    status: "complete",
    route: { status: "transferred" },
    waypointResults: null,
    waypointCounts: { requested: 0, transferred: 0, skipped: 0, unknown: 0 },
};
const unconfirmedOutcome = {
    status: "unknown",
    route: { status: "transferred" },
    remoteResource: { id: "remote", url: "https://example.com/routes/remote" },
    waypointResults: [
        { id: "water", status: "unknown", reason: "waypoint_not_confirmed" },
        { id: "unexpanded", status: "unknown", reason: "connection_changed" },
    ],
    waypointCounts: { requested: 2, transferred: 0, skipped: 0, unknown: 2 },
    warnings: ["existing_waypoint_changed", "example_internals"],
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
    `, {
        "\0fixture:i18n": String.raw`
            import { writable } from 'svelte/store';
            import messages from '#lib/i18n/locales/en.json';
            export const _ = writable((key, options) =>
                messages[key]?.replace(/\{(\w+)\}/g, (_, name) => String(options?.values?.[name] ?? '')) ?? key);
            export const locale = writable('en');
        `,
    });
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
        return route.fulfill({ json: { ok: true, result: routeOnlyOutcome } });
    });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    const send = dialog.getByRole("button", { name: /^Test Device/ });
    const scope = dialog.getByRole("checkbox", { name: "Route with waypoints for Test Device" });
    await expect(send).toContainText("Route only");
    await expect(dialog.getByRole("checkbox")).toHaveCount(1);
    await expect(scope).not.toBeChecked();
    await scope.focus();
    await page.keyboard.press("Tab");
    await expect(send).toBeFocused();
    await page.keyboard.press("Enter");
    await expect(dialog.getByRole("status")).toContainText("Transfer to Test Device completed.");
    await expect(dialog).not.toContainText("There were no waypoints to transfer.");
    expect(writes).toEqual([{ pluginId: "device", trailId: "trail", share: "shared", protocol: "v2", includeWaypoints: false }]);
});

test("discloses original GPX waypoints for the legacy scope without changing its wire request", async ({ page }) => {
    const writes: unknown[] = [];
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        writes.push(route.request().postDataJSON());
        return route.fulfill({ json: { ok: true } });
    });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    const legacy = dialog.getByRole("button", { name: /^Legacy Device/ });
    await expect(legacy).toContainText("Stored GPX file (may include original waypoints)");
    await expect(legacy).not.toContainText("Route only");
    await expect(dialog.getByRole("checkbox", { name: /Legacy Device/ })).toHaveCount(0);
    await legacy.click();
    await expect(dialog.getByRole("status")).toContainText("Transfer to Legacy Device completed.");
    expect(writes).toEqual([{ pluginId: "legacy", trailId: "trail", share: "shared" }]);
});

test("keeps an unconfirmed waypoint result on reopen without a duplicate send action", async ({ page }) => {
    const writes: unknown[] = [];
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        writes.push(route.request().postDataJSON());
        return route.fulfill({ json: { ok: false, result: unconfirmedOutcome } });
    });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    await dialog.getByRole("checkbox", { name: "Route with waypoints for Test Device" }).check();
    await expect(dialog.getByRole("button", { name: /^Test Device/ })).toContainText("Route with waypoints");
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    const receipt = dialog.getByRole("status");
    await expect(receipt).toHaveAccessibleName("The outcome of the transfer to Test Device is unknown.");
    await expect(receipt).toBeFocused();
    await expect(receipt).toContainText("Water stop");
    await expect(receipt).toContainText("Waypoint name unavailable");
    await expect(receipt).toContainText("At least one waypoint could not be matched to what was sent.");
    await expect(receipt).toContainText("Existing waypoints at the destination could not be confirmed unchanged.");
    await expect(receipt).toContainText("The plugin connection or access to the route changed");
    await expect(receipt).toContainText("The plugin reported an additional notice");
    await expect(receipt).not.toContainText(/waypoint_not_confirmed|existing_waypoint_changed|connection_changed|example_internals/);
    await expect(receipt).toContainText("Check there before sending again to avoid duplicates.");
    await expect(dialog.getByRole("link")).toHaveAttribute("href", "https://example.com/routes/remote");
    await dialog.getByRole("button", { name: "Close", exact: true }).click();
    await page.getByTestId("open").click();
    await expect(receipt).toBeFocused();
    await expect(dialog.getByRole("button", { name: /^Test Device|Back to selection|New transfer/ })).toHaveCount(0);
    expect(writes).toEqual([{ pluginId: "device", trailId: "trail", share: "shared", protocol: "v2", includeWaypoints: true }]);
});

test("an accepted route without an ID is partial with no waypoint follow-up or resend action", async ({ page }) => {
    await page.route("**/api/v1/plugin-system/trail-send", (route) => route.fulfill({ json: { ok: false, result: {
        status: "partial",
        route: { status: "transferred", reason: "upload_id_missing" },
        waypointResults: [{ id: "water", status: "not_transferred", reason: "upload_id_missing" }],
        waypointCounts: { requested: 1, transferred: 0, skipped: 1, unknown: 0 },
    } } }));
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    await dialog.getByRole("checkbox", { name: "Route with waypoints for Test Device" }).check();
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog.getByRole("status")).toHaveAccessibleName("Transfer to Test Device partially completed.");
    await expect(dialog).toContainText("The destination accepted the route but did not return a usable route ID. No waypoints were sent.");
    await expect(dialog).toContainText("Check there before sending again to avoid duplicates.");
    await expect(dialog.getByRole("link")).toHaveCount(0);
    await expect(dialog.getByRole("button", { name: /^Test Device|Back to selection|New transfer/ })).toHaveCount(0);
});

test("shows a lost response as unknown and does not retry", async ({ page }) => {
    let calls = 0;
    await page.route("**/api/v1/plugin-system/trail-send", (route) => { calls++; return route.abort("failed"); });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog).toContainText("The outcome of the transfer to Test Device is unknown.");
    await expect(dialog).toContainText("Check there before sending again to avoid duplicates.");
    await expect(dialog.getByRole("button", { name: /^Test Device|Back to selection|New transfer/ })).toHaveCount(0);
    expect(calls).toBe(1);
});

test("explains a busy rejection and preserves scope on return without resending", async ({ page }) => {
    let calls = 0;
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        calls++;
        return route.fulfill({ status: 409, json: { data: { operation: { code: "plugin_instance_busy" } } } });
    });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    const scope = dialog.getByRole("checkbox", { name: "Route with waypoints for Test Device" });
    await scope.check();
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog).toContainText("The plugin connection is busy.");
    await expect(dialog).not.toContainText("Check there before sending again");
    await dialog.getByRole("button", { name: "Back to selection" }).click();
    await expect(scope).toBeChecked();
    await expect(scope).toBeFocused();
    expect(calls).toBe(1);
});

test("explains the GPX size preflight failure without displaying raw error text", async ({ page }) => {
    await page.route("**/api/v1/plugin-system/trail-send", (route) => route.fulfill({ status: 400, json: {
        data: { operation: { code: "send_gpx_too_large", message: "internal failure details" } },
    } }));
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog).toContainText("The GPX file exceeds the 8 MiB limit for this transfer.");
    await expect(dialog).not.toContainText(/send_gpx_too_large|internal failure details/);
});

test("a complete opt-in with no points says so and allows a fresh explicit transfer", async ({ page }) => {
    const writes: unknown[] = [];
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        const body = route.request().postDataJSON();
        writes.push(body);
        return route.fulfill({ json: body.protocol === "v2" ? { ok: true, result: routeOnlyOutcome } : { ok: true } });
    });
    await page.getByTestId("open").click();
    const dialog = page.locator("dialog[open]");
    const scope = dialog.getByRole("checkbox", { name: "Route with waypoints for Test Device" });
    await scope.check();
    await dialog.getByRole("button", { name: /^Test Device/ }).click();
    await expect(dialog).toContainText("There were no waypoints to transfer.");
    await dialog.getByRole("button", { name: "New transfer" }).click();
    await expect(scope).not.toBeChecked();
    await expect(scope).toBeFocused();
    expect(writes).toEqual([{ pluginId: "device", trailId: "trail", share: "shared", protocol: "v2", includeWaypoints: true }]);
    await dialog.getByRole("button", { name: /^Legacy Device/ }).click();
    await expect(dialog).toContainText("Transfer to Legacy Device completed.");
    expect(writes[1]).toEqual({ pluginId: "legacy", trailId: "trail", share: "shared" });
});

test("a receipt arriving after close does not take focus until reopened", async ({ page }) => {
    let release!: () => void;
    const responseGate = new Promise<void>((resolve) => { release = resolve; });
    await page.route("**/api/v1/plugin-system/trail-send", async (route) => {
        await responseGate;
        await route.fulfill({ json: { ok: true, result: routeOnlyOutcome } });
    });
    const opener = page.getByTestId("open");
    try {
        await opener.click();
        const dialog = page.locator("dialog");
        await dialog.getByRole("button", { name: /^Test Device/ }).click();
        await expect(dialog.getByRole("status")).toContainText("Sending …");
        await dialog.getByRole("button", { name: "Close", exact: true }).click();
        await opener.focus();
        release();
        await expect(dialog.locator('[role="status"]')).toContainText("Transfer to Test Device completed.");
        await expect(opener).toBeFocused();
        await opener.click();
        await expect(dialog.getByRole("status")).toBeFocused();
    } finally {
        release();
    }
});
