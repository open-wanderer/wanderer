import type { TrailSendRequest } from "#lib/models/plugin_send.ts";
import { expect, test, type Page, type Route } from "@playwright/test";
import { buildTrailModalFixture, englishI18nFixture, mountTrailModalFixture } from "./trail-modal-fixture";

const routeOnlyOutcome = {
    status: "complete",
    route: { status: "transferred" },
    waypointResults: null,
    waypointCounts: { requested: 0, transferred: 0, skipped: 0, unknown: 0 },
};
const waypointOutcome = {
    ...routeOnlyOutcome,
    waypointResults: [{ id: "water", status: "transferred" }],
    waypointCounts: { requested: 1, transferred: 1, skipped: 0, unknown: 0 },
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
const plugin = (id: string, name: string, send?: { protocol: string; waypoints: boolean }, capabilities: string[] = []) => ({
    id, name, status: "available", send, capabilities, type: "trails",
    icon: "/test-light.svg", iconDark: "/test-dark.svg",
    manifest: { auth: {}, metadata: {}, hostConfig: { sendWaypoints: true } },
});
const plugins = [
    plugin("device", "Test Device", { protocol: "v2", waypoints: true }),
    plugin("second", "Second Device", { protocol: "v2", waypoints: true }),
    plugin("route", "Route Device", { protocol: "v2", waypoints: false }),
    plugin("legacy", "Legacy Device", undefined, ["prepare_trail_send.v1"]),
    plugin("unsupported", "Unsupported Device", undefined, ["prepare_trail_send.v2"]),
    plugin("disabled", "Disabled Device", { protocol: "v2", waypoints: true }),
    plugin("other", "Other Account Device", { protocol: "v2", waypoints: true }),
];
const instance = (plugin_id: string, setting: unknown, user = "tester", enabled = true) => ({
    id: `instance-${plugin_id}-${user}`, plugin_id, user, enabled,
    status: enabled ? "configured" : "disabled",
    config: { host: { sendWaypoints: setting }, plugin: { sendWaypoints: true } },
});
const defaults = [
    instance("device", true), instance("second", false), instance("route", true),
    instance("legacy", true), instance("unsupported", true), instance("disabled", true, "tester", false),
    instance("other", true, "another-user"),
];

let bundle: string;
test.beforeAll(async () => {
    bundle = await buildTrailModalFixture(false, `
        <script>
            import Send from '#lib/components/trail/trail_send_modal.svelte';
            import { currentUser } from '#lib/stores/user_store.ts';
            let modal;
            let pickerMounted = $state(true);
            let trail = $state({ id: 'trail', name: 'Trail', expand: { waypoints_via_trail: [{ id: 'water', name: 'Water stop' }] } });
            let share = $state('shared');
            window.userSubscriptions = 0;
            const subscribe = currentUser.subscribe;
            currentUser.subscribe = (...args) => {
                const unsubscribe = subscribe(...args);
                window.userSubscriptions++;
                return () => { unsubscribe(); window.userSubscriptions--; };
            };
            window.changeUser = id => currentUser.set(id ? { id } : null);
            window.changeTrail = id => { trail = id ? { ...trail, id, name: 'New trail' } : undefined; };
            window.changeShare = token => { share = token; };
            window.removePicker = () => { pickerMounted = false; };
        </script>
        <button data-testid="open" onclick={() => modal.openModal()}>Open</button>
        <button data-testid="background">Other action</button>
        {#if pickerMounted}<Send {trail} {share} bind:this={modal} />{/if}
    `, {
        "\0fixture:toast": `
            export function show_toast(toast, duration = 3000) {
                (window.toasts ??= []).push(toast);
                (window.toastDurations ??= []).push(duration);
            }
        `,
        "\0fixture:i18n": englishI18nFixture,
    });
});

test.beforeEach(async ({ page }) => {
    await mountTrailModalFixture(page, bundle);
    await page.route("**/api/v1/plugin-system/plugins", (route) => route.fulfill({ json: { items: plugins } }));
    await mockInstances(page, () => defaults);
});

function mockInstances(page: Page, items: () => unknown[]) {
    return page.route((url) => url.pathname === "/api/v1/plugin-instance", (route) => route.fulfill({ json: { items: items() } }));
}

async function open(page: Page) {
    await page.getByTestId("open").click();
    return page.locator("dialog[open]");
}

const button = (dialog: ReturnType<Page["locator"]>, name = "Test Device") =>
    dialog.getByRole("button", { name, exact: true });
const feedback = (dialog: ReturnType<Page["locator"]>, name: string) => dialog.getByRole("status", { name });
const successToast = { type: "success", icon: "check", text: "Trail sent" };
const unknownToast = {
    type: "warning", icon: "triangle-exclamation",
    text: "The outcome of the transfer is unknown. Check the destination before sending again to avoid duplicates.",
};
const toasts = (page: Page) => page.evaluate(() => (window as any).toasts ?? []);
const request = (pluginId: string, includeWaypoints: boolean, trailId = "trail") =>
    ({ pluginId, trailId, share: "shared", protocol: "v2", includeWaypoints });

async function mockTrailSend(page: Page, respond: (route: Route, body: TrailSendRequest, call: number) => Promise<void>) {
    const writes: TrailSendRequest[] = [];
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        const body = route.request().postDataJSON() as TrailSendRequest;
        writes.push(body);
        return respond(route, body, writes.length);
    });
    return writes;
}

test("accepts a large complete receipt after a single opted-in send", async ({ page }) => {
    const waypointResults = Array.from({ length: 2001 }, (_, i) => ({ id: `saved-${i}`, status: "transferred" }));
    const writes = await mockTrailSend(page, (route) => route.fulfill({ json: { ok: true, result: {
        ...waypointOutcome, waypointResults,
        waypointCounts: { requested: waypointResults.length, transferred: waypointResults.length, skipped: 0, unknown: 0 },
    } } }));
    const dialog = await open(page);
    await button(dialog).click();
    await expect(dialog).toHaveCount(0);
    expect(await toasts(page)).toEqual([successToast]);
    expect(writes).toEqual([request("device", true)]);
});

test("a failed receipt keeps the safe destination and point details without resending", async ({ page }) => {
    const writes = await mockTrailSend(page, (route) => route.fulfill({ json: { ok: false, result: {
        ...routeOnlyOutcome, status: "failed", route: { status: "not_transferred", reason: "provider_request_rejected" },
        remoteResource: { id: "target", url: "https://example.com/routes/target" },
        waypointResults: [{ id: "water", status: "not_transferred", reason: "provider_request_rejected" }],
        waypointCounts: { requested: 1, transferred: 0, skipped: 1, unknown: 0 },
    } } }));
    const dialog = await open(page);
    await button(dialog).click();
    const notice = feedback(dialog, "Transfer to Test Device failed.");
    await expect(notice).toContainText(/Water stop:\s+not transferred/);
    await expect(notice.getByRole("link")).toHaveAttribute("href", "https://example.com/routes/target");
    await expect(button(dialog)).toBeEnabled();
    expect(writes).toEqual([request("device", true)]);
});

test("summarizes a definitive waypoint confirmation size refusal with the full count and one provider-neutral reason", async ({ page }) => {
    const reason = "waypoint_readback_too_large";
    const waypointResults = Array.from({ length: 7000 }, (_, i) => ({ id: `saved-${i}`, status: "not_transferred", reason }));
    const writes = await mockTrailSend(page, (route) => route.fulfill({ json: { ok: false, result: {
        status: "failed", route: { status: "not_transferred", reason },
        waypointResults, waypointCounts: { requested: 7000, transferred: 0, skipped: 7000, unknown: 0 },
    } } }));
    const dialog = await open(page);
    await button(dialog).click();
    const notice = feedback(dialog, "Transfer to Test Device failed.");
    await expect(notice).toBeFocused();
    await expect(notice).toContainText("Waypoints: 0 of 7000 transferred, 7000 not transferred, 0 unconfirmed.");
    await expect(notice.getByRole("listitem")).toHaveText([
        "The response needed to confirm these waypoints would exceed 4 MiB. The route and waypoints were not sent.",
    ]);
    await expect(notice.getByRole("link")).toHaveCount(0);
    await expect(notice).not.toContainText(/Hammerhead|2000|2,000|20 MiB|waypoint_readback_too_large/);
    expect(writes).toEqual([request("device", true)]);
});

async function checkMixedPicker(page: Page, touch: boolean) {
    if (touch) {
        await page.evaluate(() => {
            const viewport = document.createElement("meta");
            viewport.name = "viewport";
            viewport.content = "width=device-width, initial-scale=1";
            document.head.append(viewport);
        });
    }
    await page.route("**/test-light.svg", (route) => route.fulfill({
        contentType: "image/svg+xml",
        body: '<svg xmlns="http://www.w3.org/2000/svg" width="36" height="36"><circle cx="18" cy="18" r="16"/></svg>',
    }));
    const providerNames = ["Test Device", "Second Device", "Route Device", "Legacy Device"];
    const writes = await mockTrailSend(page, (route, body) =>
        route.fulfill({ json: body.protocol === "v2" ? {
            ok: true,
            result: { ...(body.includeWaypoints ? waypointOutcome : routeOnlyOutcome), remoteResource: { url: "https://example.com/trail" } },
        } : { ok: true } }));
    const dialog = await open(page);
    for (const name of providerNames) {
        const provider = button(dialog, name);
        await expect(provider).toHaveText(name, { useInnerText: true });
        await expect(provider).not.toHaveAccessibleDescription(/.+/);
        await expect(provider).not.toHaveAttribute("title");
        await expect(provider.locator("img")).toBeVisible();
        await expect(provider.locator("img")).toHaveAttribute("src", "/test-light.svg");
    }
    await expect(dialog.getByRole("checkbox")).toHaveCount(0);
    await expect(dialog.getByRole("button", { name: /Unsupported|Disabled|Other Account/ })).toHaveCount(0);
    const bounds = (await dialog.boundingBox())!;
    expect(bounds.x).toBeGreaterThanOrEqual(0);
    expect(bounds.x + bounds.width).toBeLessThanOrEqual(page.viewportSize()!.width);
    await dialog.getByRole("button", { name: "Close modal" }).focus();
    for (const name of providerNames) {
        await page.keyboard.press("Tab");
        await expect(button(dialog, name)).toBeFocused();
    }
    if (touch) await button(dialog).tap();
    else {
        for (const name of providerNames.slice(0, -1).reverse()) {
            await page.keyboard.press("Shift+Tab");
            await expect(button(dialog, name)).toBeFocused();
        }
        await page.keyboard.press("Enter");
    }
    await expect(dialog).toHaveCount(0);
    await expect(page.getByTestId("open")).toBeFocused();
    expect(await toasts(page)).toEqual([successToast]);
    for (const provider of providerNames.slice(1)) {
        await open(page);
        if (touch) await button(dialog, provider).tap();
        else await button(dialog, provider).click();
        await expect(dialog).toHaveCount(0);
    }
    expect(writes).toEqual([
        request("device", true), request("second", false), request("route", false),
        { pluginId: "legacy", trailId: "trail", share: "shared" },
    ]);
    await open(page);
    await expect(dialog.getByRole("link")).toHaveCount(0);
}

test("desktop picker shows only logos and names and sends to each eligible provider", ({ page }) =>
    checkMixedPicker(page, false));

test.describe("mobile picker", () => {
    test.use({ viewport: { width: 390, height: 720 }, isMobile: true, hasTouch: true });
    test("shows only logos and names and sends to each eligible provider by touch", ({ page }) =>
        checkMixedPicker(page, true));
});

test("uses the dark logo with the same accessible provider action", async ({ page, context }) => {
    await context.addInitScript(() => { document.documentElement?.classList.add("dark"); });
    // Reload the synthetic fixture with the preferred theme before its theme store initializes.
    await page.emulateMedia({ colorScheme: "dark" });
    await mountTrailModalFixture(page, bundle);
    await page.route("**/api/v1/plugin-system/plugins", (route) => route.fulfill({ json: { items: plugins } }));
    await mockInstances(page, () => defaults);
    const dialog = await open(page);
    await expect(button(dialog).locator("img")).toHaveAttribute("src", "/test-dark.svg");
});

test("missing, malformed or differently scoped settings cannot opt the current instance in", async ({ page }) => {
    let setting: unknown;
    await mockInstances(page, () => [instance("device", true, "another-user"), instance("second", true), instance("device", setting)]);
    const writes = await mockTrailSend(page, (route) => route.fulfill({ json: { ok: true, result: routeOnlyOutcome } }));
    for (const value of [undefined, "true", 1, { enabled: true }, false]) {
        setting = value;
        const dialog = await open(page);
        await button(dialog).click();
        await expect(dialog).toHaveCount(0);
    }
    expect(writes).toEqual(Array.from({ length: 5 }, () => request("device", false)));
});

test("does not silently send when saved scope changes and rereads it on reopen", async ({ page }) => {
    let setting = true;
    await mockInstances(page, () => [instance("device", setting)]);
    const writes = await mockTrailSend(page, (route, body) =>
        route.fulfill({ json: { ok: true, result: body.includeWaypoints ? waypointOutcome : routeOnlyOutcome } }));
    const dialog = await open(page);
    await expect(button(dialog)).toBeEnabled();
    setting = false;
    await button(dialog).click();
    await expect(dialog.getByRole("status")).toHaveText(
        "The plugin or its send settings changed. Nothing was sent. Check Plugin Settings.",
    );
    expect(writes).toEqual([]);
    await button(dialog).click();
    await expect(dialog).toHaveCount(0);
    expect(writes).toEqual([request("device", false)]);
    setting = true;
    await open(page);
    await button(dialog).click();
    await expect(dialog).toHaveCount(0);
    expect(writes).toEqual([request("device", false), request("device", true)]);
    await page.evaluate(() => (window as any).changeUser("other-account"));
    await open(page);
    await expect(button(dialog)).toHaveCount(0);
    await expect(dialog.getByRole("link", { name: "Plugins" })).toBeVisible();
});

test("account, logout, trail and share changes ask for a reload rather than reporting a failure", async ({ page }) => {
    let reads = 0;
    await mockInstances(page, () => { reads++; return defaults; });
    const writes = await mockTrailSend(page, (route) => route.abort());
    const dialog = await open(page);
    const reload = dialog.getByRole("button", { name: "Reload" });
    await expect(button(dialog)).toBeEnabled();
    for (const [change, value, nextName, expectedReads] of [
        ["changeUser", "another-user", "Other Account Device", 2],
        ["changeUser", null, null, 2],
        ["changeUser", "tester", "Test Device", 3],
        ["changeTrail", "different-trail", "Test Device", 4],
        ["changeShare", "different-token", "Test Device", 5],
    ] as const) {
        await page.evaluate(({ change, value }) => (window as any)[change](value), { change, value });
        await expect(dialog.getByRole("status")).toHaveText("Reload to see the plugins available now.");
        await expect(dialog.getByRole("alert")).toHaveCount(0);
        await expect(dialog.getByRole("button", { name: /Device/ })).toHaveCount(0);
        expect(reads).toBe(expectedReads - (nextName ? 1 : 0));
        await reload.click();
        if (nextName) await expect(button(dialog, nextName)).toBeEnabled();
        else await expect(dialog.getByRole("link", { name: "Plugins" })).toBeVisible();
        await expect(reload).toHaveCount(0);
    }
    expect(reads).toBe(5);
    expect(writes).toEqual([]);
});

test("an invalidated pending load cannot replace a newer load or announce its failure", async ({ page }) => {
    let release!: () => void;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    let reads = 0;
    await page.route((url) => url.pathname === "/api/v1/plugin-instance", async (route) => {
        if (++reads === 1) {
            await gate;
            return route.fulfill({ status: 500, json: {} });
        }
        return route.fulfill({ json: { items: defaults } });
    });
    try {
        const dialog = await open(page);
        await expect.poll(() => reads).toBe(1);
        await page.evaluate(() => {
            (window as any).changeUser("another-user");
            (window as any).changeUser("tester");
        });
        await expect(dialog.getByRole("status")).toHaveText("Reload to see the plugins available now.");
        await dialog.getByRole("button", { name: "Reload" }).click();
        await expect(button(dialog)).toBeEnabled();
        const settled = page.waitForResponse((response) =>
            new URL(response.url()).pathname === "/api/v1/plugin-instance" && response.status() === 500,
        );
        release();
        await settled;
        await expect(dialog.getByRole("alert")).toHaveCount(0);
        await expect(button(dialog)).toBeEnabled();
        expect(reads).toBe(2);
    } finally {
        release();
    }
});

test("reloaded choices show a neutral wait message only while an invalidated preflight blocks sending", async ({ page }) => {
    let release!: () => void;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    let reads = 0;
    await page.route((url) => url.pathname === "/api/v1/plugin-instance", async (route) => {
        if (++reads === 2) await gate;
        return route.fulfill({ json: { items: defaults } });
    });
    const writes = await mockTrailSend(page, (route) => route.abort());
    try {
        const dialog = await open(page);
        const status = dialog.getByRole("status");
        await expect(button(dialog)).toBeEnabled();
        await expect(status).toHaveCount(0);
        await button(dialog).click();
        await expect.poll(() => reads).toBe(2);
        await expect(status).toHaveText("Sending …");
        await page.evaluate(() => (window as any).changeUser("another-user"));
        await expect(status).toHaveText("Reload to see the plugins available now.");
        await dialog.getByRole("button", { name: "Reload" }).click();
        const current = button(dialog, "Other Account Device");
        await expect(current).toBeDisabled();
        await expect(status).toHaveText("Please wait until sending is available again.");
        await expect(button(dialog)).toHaveCount(0);
        await current.focus();
        await page.keyboard.press("Enter");
        release();
        await expect(current).toBeEnabled();
        await expect(status).toHaveCount(0);
        await expect(dialog.getByRole("alert")).toHaveCount(0);
        await expect(button(dialog)).toHaveCount(0);
        expect(reads).toBe(3);
        expect(writes).toEqual([]);
        expect(await toasts(page)).toEqual([]);
    } finally {
        release();
    }
});

test("only a real failure loading the current choices is an alert", async ({ page }) => {
    await page.route((url) => url.pathname === "/api/v1/plugin-instance", (route) => route.fulfill({ status: 500, json: {} }));
    const dialog = await open(page);
    await expect(dialog.getByRole("alert")).toHaveText("The available plugins could not be loaded.");
    await expect(dialog.getByRole("button", { name: "Reload" })).toBeVisible();
    await page.evaluate(() => (window as any).changeTrail("different-trail"));
    await expect(dialog.getByRole("status")).toHaveText("Reload to see the plugins available now.");
    await expect(dialog.getByRole("alert")).toHaveCount(0);
});

test("retains an unknown result with names, reasons and safe link without blocking other providers", async ({ page }) => {
    const writes = await mockTrailSend(page, (route, body) => route.fulfill({ json: body.pluginId === "device"
        ? { ok: false, result: unconfirmedOutcome } : { ok: true } }));
    const dialog = await open(page);
    await button(dialog).click();
    const notice = feedback(dialog, "The outcome of the transfer to Test Device is unknown.");
    await expect(notice).toBeFocused();
    for (const text of [
        "Route transferred.", "Waypoints: 0 of 2 transferred, 0 not transferred, 2 unconfirmed.",
        "Water stop", "Waypoint name unavailable", "At least one waypoint could not be matched to what was sent.",
        "Existing waypoints at the destination could not be confirmed unchanged.",
        "The plugin connection or access to the route changed", "The plugin reported an additional notice",
        "Check there before sending again to avoid duplicates.",
    ]) await expect(notice).toContainText(text);
    await expect(notice).not.toContainText(/waypoint_not_confirmed|existing_waypoint_changed|connection_changed|example_internals|unexpanded/);
    await expect(notice.getByRole("link")).toHaveAttribute("href", "https://example.com/routes/remote");
    await expect(notice.getByRole("link")).toHaveAttribute("rel", "noopener noreferrer");
    await expect(button(dialog)).toBeDisabled();
    await expect(button(dialog)).toHaveAccessibleDescription(/outcome of the transfer to Test Device is unknown.*avoid duplicates/i);
    await expect(button(dialog, "Legacy Device")).not.toHaveAttribute("aria-describedby");
    await dialog.getByRole("button", { name: "Close", exact: true }).click();
    await open(page);
    await expect(notice).toBeFocused();
    await expect(button(dialog)).toBeDisabled();
    await expect(button(dialog)).toHaveAccessibleDescription(/outcome of the transfer to Test Device is unknown/i);
    await button(dialog).focus();
    await page.keyboard.press("Enter");
    await expect(button(dialog, "Legacy Device")).toBeEnabled();
    expect(writes).toEqual([request("device", true)]);
    expect(await toasts(page)).toEqual([]);
    await button(dialog, "Legacy Device").click();
    await expect(dialog).toHaveCount(0);
    await open(page);
    await expect(notice).toBeVisible();
    await expect(button(dialog)).toBeDisabled();
    await page.keyboard.press("Escape");
    await page.evaluate(() => (window as any).changeTrail("different-trail"));
    await open(page);
    await expect(notice).toHaveCount(0);
    await expect(button(dialog)).toBeEnabled();
});

test("a partial transfer with one provider shows the actual counts and cannot be repeated on reopen", async ({ page }) => {
    await mockInstances(page, () => [instance("device", true)]);
    await page.route("**/api/v1/plugin-system/trail-send", (route) => route.fulfill({ json: { ok: false, result: {
        status: "partial",
        route: { status: "transferred", reason: "upload_id_missing" },
        waypointResults: [{ id: "water", status: "not_transferred", reason: "upload_id_missing" }],
        waypointCounts: { requested: 1, transferred: 0, skipped: 1, unknown: 0 },
    } } }));
    const dialog = await open(page);
    await button(dialog).click();
    const notice = feedback(dialog, "Transfer to Test Device partially completed.");
    await expect(notice).toContainText("The destination accepted the route but did not return a usable route ID. No waypoints were sent.");
    await expect(notice).toContainText("Check there before sending again to avoid duplicates.");
    await expect(notice).toContainText(/Water stop:\s+not transferred/);
    await expect(notice.getByRole("link")).toHaveCount(0);
    await page.keyboard.press("Escape");
    await open(page);
    await expect(notice).toBeFocused();
    await expect(button(dialog)).toBeDisabled();
    expect(await toasts(page)).toEqual([]);
});

test("shows a lost response as unknown and does not retry", async ({ page }) => {
    const writes = await mockTrailSend(page, (route) => route.abort("failed"));
    const dialog = await open(page);
    await button(dialog).click();
    await expect(feedback(dialog, "The outcome of the transfer to Test Device is unknown."))
        .toContainText("Check there before sending again to avoid duplicates.");
    await expect(button(dialog)).toBeDisabled();
    expect(writes).toHaveLength(1);
});

for (const [status, code, message] of [
    [409, "plugin_instance_busy", "The plugin connection is busy."],
    [400, "send_gpx_too_large", "The GPX file exceeds the 8 MiB limit for this transfer."],
    [400, "send_input_too_large", "The data prepared for the plugin exceeds the 20 MiB limit. Nothing was sent."],
] as const) {
    test(`explains ${code} and keeps an explicit retry without showing internal details`, async ({ page }) => {
        const writes = await mockTrailSend(page, (route) =>
            route.fulfill({ status, json: { data: { operation: { code, message: "internal failure details" } } } }));
        const dialog = await open(page);
        await button(dialog).click();
        const notice = feedback(dialog, "Transfer to Test Device failed.");
        await expect(notice).toContainText(message);
        await expect(notice).not.toContainText(/Check there before sending again|internal failure details/);
        await expect(notice).not.toContainText(code);
        await expect(button(dialog)).toBeEnabled();
        expect(writes).toEqual([request("device", true)]);
        expect(await toasts(page)).toEqual([]);
    });
}

test("a late transfer limit does not imply that nothing was sent", async ({ page }) => {
    const writes = await mockTrailSend(page, (route) =>
        route.fulfill({ json: { ok: false, result: { ...unconfirmedOutcome, warnings: ["transfer_limit_exceeded"] } } }));
    const dialog = await open(page);
    await button(dialog).click();
    const notice = feedback(dialog, "The outcome of the transfer to Test Device is unknown.");
    await expect(notice).toContainText("A transfer step exceeded a size or processing limit.");
    await expect(notice).toContainText("Route transferred.");
    await expect(notice).not.toContainText(/nothing was sent|20 MiB|transfer_limit_exceeded/i);
    await expect(button(dialog)).toBeDisabled();
    expect(writes).toEqual([request("device", true)]);
});

for (const caveat of ["no points", "warning"]) {
    test(`shows ${caveat} inline without an immediate repeat and allows a later explicit send`, async ({ page }) => {
        const result = caveat === "no points" ? routeOnlyOutcome : {
            ...waypointOutcome,
            waypointResults: [{ id: "water", status: "transferred", reason: "waypoint_icon_generic" }],
            remoteResource: { url: "https://example.com/demo-route" },
        };
        const writes = await mockTrailSend(page, (route, _body, call) =>
            route.fulfill({ json: { ok: true, result: call === 1 ? result : waypointOutcome } }));
        const dialog = await open(page);
        await button(dialog).click();
        const notice = feedback(dialog, "Transfer to Test Device completed.");
        if (caveat === "no points") {
            await expect(notice).toContainText("There were no waypoints to transfer.");
            await expect(button(dialog)).toHaveAccessibleDescription(/There were no waypoints to transfer/);
        } else {
            await expect(notice).toContainText("Water stop");
            await expect(notice).toContainText("use a general symbol on the target device.");
            await expect(notice.getByRole("link")).toHaveAttribute("href", "https://example.com/demo-route");
        }
        await expect(button(dialog)).toBeDisabled();
        await expect(dialog.getByRole("button", { name: /New transfer|Back to selection/ })).toHaveCount(0);
        expect(await toasts(page)).toEqual([]);
        await page.keyboard.press("Escape");
        await open(page);
        await expect(notice).toBeFocused();
        await expect(button(dialog)).not.toHaveAttribute("aria-describedby");
        await button(dialog).click();
        await expect(dialog).toHaveCount(0);
        expect(writes).toEqual([request("device", true), request("device", true)]);
    });
}

test("guards rapid clicks and a close/reopen during an in-flight send without stealing background focus", async ({ page }) => {
    let release!: () => void;
    const responseGate = new Promise<void>((resolve) => { release = resolve; });
    const writes = await mockTrailSend(page, async (route) => {
        await responseGate;
        await route.fulfill({ json: { ok: false, result: unconfirmedOutcome } });
    });
    try {
        const dialog = await open(page);
        const send = button(dialog);
        await send.focus();
        await page.keyboard.press("Enter");
        await page.keyboard.press("Enter");
        await expect(dialog.getByRole("status")).toContainText("Sending …");
        await expect(send.locator(".spinner")).toBeAttached();
        await expect(send).toBeDisabled();
        await expect(send).not.toHaveAttribute("aria-describedby");
        await expect.poll(() => writes).toEqual([request("device", true)]);
        await page.keyboard.press("Escape");
        await open(page);
        await expect(send).toBeDisabled();
        await page.keyboard.press("Escape");
        const background = page.getByTestId("background");
        await background.focus();
        release();
        await expect(page.locator('dialog [role="status"]')).toContainText("The outcome of the transfer");
        await expect.poll(() => toasts(page)).toEqual([unknownToast]);
        await expect(background).toBeFocused();
        await open(page);
        await expect(feedback(dialog, "The outcome of the transfer to Test Device is unknown.")).toBeFocused();
        await expect(send).toBeDisabled();
        expect(await toasts(page)).toEqual([unknownToast]);
        expect(writes).toEqual([request("device", true)]);
    } finally {
        release();
    }
});

for (const change of ["same account", "different account", "logout"]) {
    test(`a late clean result after switching trail is handled for ${change}`, async ({ page }) => {
        let release!: () => void;
        const gate = new Promise<void>((resolve) => { release = resolve; });
        const writes = await mockTrailSend(page, async (route) => {
            await gate;
            await route.fulfill({ json: { ok: true, result: waypointOutcome } });
        });
        try {
            const dialog = await open(page);
            await button(dialog).click();
            await expect.poll(() => writes).toEqual([request("device", true)]);
            await page.keyboard.press("Escape");
            // No single trail during the intermediate multi-selection.
            await page.evaluate(() => (window as any).changeTrail(null));
            await page.evaluate(() => (window as any).changeTrail("different-trail"));
            if (change !== "same account") {
                await page.evaluate((logout) => (window as any).changeUser(logout ? null : "other-user"), change === "logout");
            }
            await open(page);
            const close = dialog.getByRole("button", { name: "Close modal" });
            await close.focus();
            release();
            await expect(dialog.getByText("Sending …")).toHaveCount(0);
            await expect(close).toBeFocused();
            await expect(dialog).toBeVisible();
            expect(await toasts(page)).toEqual(change === "same account"
                ? [{ ...successToast, text: "Trail sent: Trail" }] : []);
            expect(writes).toEqual([request("device", true)]);
        } finally {
            release();
        }
    });
}

test("does not send after closing during the settings check, even if the picker reopens", async ({ page }) => {
    const dialog = await open(page);
    await expect(button(dialog)).toBeEnabled();
    let release!: () => void;
    const settingsGate = new Promise<void>((resolve) => { release = resolve; });
    let checks = 0;
    let writes = 0;
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        writes++;
        return route.fulfill({ json: { ok: true, result: waypointOutcome } });
    });
    await page.route((url) => url.pathname === "/api/v1/plugin-instance", async (route) => {
        if (++checks === 1) await settingsGate;
        await route.fulfill({ json: { items: defaults } });
    });
    try {
        await button(dialog).click();
        await expect.poll(() => checks).toBe(1);
        await page.keyboard.press("Escape");
        await open(page);
        await expect(button(dialog)).toBeDisabled();
        release();
        await expect(button(dialog)).toBeEnabled();
        expect(writes).toBe(0);
    } finally {
        release();
    }
});

const partialOutcome = {
    ...unconfirmedOutcome,
    status: "partial",
};
const unmountedCases = [
    { label: "clean", json: { ok: true, result: waypointOutcome }, toast: {
        ...successToast, text: "The previous trail was sent.",
    } },
    { label: "partial", json: { ok: false, result: partialOutcome }, toast: {
        type: "warning", icon: "triangle-exclamation",
        text: "The transfer was only partially completed. Check the destination before sending again to avoid duplicates.",
    } },
    { label: "unknown", json: { ok: false, result: unconfirmedOutcome }, toast: unknownToast },
    { label: "failed", json: { data: { operation: { code: "send_input_changed" } } }, status: 400, toast: {
        type: "error", icon: "close", text: "The transfer failed.",
    } },
    { label: "no waypoints", json: { ok: true, result: routeOnlyOutcome }, toast: {
        type: "warning", icon: "triangle-exclamation",
        text: "The trail was sent, but there were no waypoints to transfer.",
    } },
    { label: "warning", json: { ok: true, result: { ...waypointOutcome, warnings: ["example_internals"] } }, toast: {
        type: "warning", icon: "triangle-exclamation",
        text: "The transfer completed with warnings. Check the destination before sending again.",
    } },
    { label: "different account", users: ["other-user"], json: { ok: true, result: waypointOutcome } },
    { label: "logout", users: [null], json: { ok: false, result: unconfirmedOutcome } },
    { label: "switch away and back", users: ["other-user", "tester"], json: { ok: false, result: partialOutcome } },
];

const userSubscriptions = (page: Page) => page.evaluate(() => (window as any).userSubscriptions);

async function removePicker(page: Page) {
    await page.keyboard.press("Escape");
    await page.evaluate(() => (window as any).removePicker());
    await expect(page.locator("dialog")).toHaveCount(0);
    await page.getByTestId("background").focus();
}

for (const outcome of unmountedCases) {
    test(`an issued send settling after the picker is unmounted: ${outcome.label}`, async ({ page }) => {
        let release!: () => void;
        const gate = new Promise<void>((resolve) => { release = resolve; });
        const writes = await mockTrailSend(page, async (route) => {
            await gate;
            await route.fulfill({ status: outcome.status ?? 200, json: outcome.json });
        });
        try {
            const dialog = await open(page);
            await button(dialog).click();
            await expect.poll(() => writes).toEqual([request("device", true)]);
            await removePicker(page);
            await expect.poll(() => userSubscriptions(page)).toBe(1);
            for (const id of outcome.users ?? []) {
                await page.evaluate((id) => (window as any).changeUser(id), id);
            }
            release();
            // The remaining send subscriber is cleaned up after the async result settles.
            await expect.poll(() => userSubscriptions(page)).toBe(0);
            expect(await toasts(page)).toEqual(outcome.toast ? [outcome.toast] : []);
            const durations = await page.evaluate(() => (window as any).toastDurations ?? []);
            expect(durations).toEqual(outcome.toast ? [outcome.label === "clean" ? 3000 : 9000] : []);
            expect(writes).toEqual([request("device", true)]);
            await expect(page.locator("dialog")).toHaveCount(0);
            await expect(page.getByTestId("background")).toBeFocused();
        } finally {
            release();
        }
    });
}

test("unmounting the picker during preflight prevents issuing the send", async ({ page }) => {
    const dialog = await open(page);
    await expect(button(dialog)).toBeEnabled();
    let release!: () => void;
    const gate = new Promise<void>((resolve) => { release = resolve; });
    let checks = 0;
    let writes = 0;
    await page.route((url) => url.pathname === "/api/v1/plugin-instance", async (route) => {
        checks++;
        await gate;
        await route.fulfill({ json: { items: defaults } });
    });
    await page.route("**/api/v1/plugin-system/trail-send", (route) => {
        writes++;
        return route.fulfill({ json: { ok: true, result: waypointOutcome } });
    });
    try {
        await button(dialog).click();
        await expect.poll(() => checks).toBe(1);
        await removePicker(page);
        await expect.poll(() => userSubscriptions(page)).toBe(1);
        release();
        await expect.poll(() => userSubscriptions(page)).toBe(0);
        expect(writes).toBe(0);
        expect(await toasts(page)).toEqual([]);
        await expect(page.getByTestId("background")).toBeFocused();
    } finally {
        release();
    }
});
