import { fileURLToPath } from "node:url";
import { expect, test, type Page } from "@playwright/test";
import { buildTrailModalFixture, englishI18nFixture, mountTrailModalFixture } from "./trail-modal-fixture";

let bundle: string;
test.beforeAll(async () => {
    const pageFile = fileURLToPath(new URL("../../../src/routes/settings/plugins/+page.svelte", import.meta.url));
    bundle = await buildTrailModalFixture(false, `
        <script>
            import PluginsPage from ${JSON.stringify(pageFile)};
            import { plugin_instances_index } from '#lib/stores/plugin_instance_store.ts';
            import { plugins_index } from '#lib/stores/plugin_store.ts';
            import { currentUser } from '#lib/stores/user_store.ts';
            window.changeSettingsUser = id => currentUser.set(id ? { id } : null);
            let data = $state();
            async function load() {
                const [pluginInstances, pluginProviders] = await Promise.all([plugin_instances_index(), plugins_index()]);
                data = { pluginInstances, pluginProviders, categories: [{ id: 'hiking', name: 'Hiking' }], subcategories: [] };
            }
        </script>
        <button data-testid="load" onclick={load}>Load settings page</button>
        {#key data}
            {#if data}<PluginsPage {data} />{/if}
        {/key}
    `, {
        "\0fixture:i18n": englishI18nFixture,
    });
});

for (const optOut of [false, true]) {
    test(`saves ${!optOut} on disabled instance creation and reloads it from the server`, ({ page }) =>
        checkConnectionCreation(page, optOut));
}

async function checkConnectionCreation(page: Page, optOut: boolean) {
    const mockPlugin = (id: string, name: string, protocol?: string, waypoints?: boolean) => ({
        id, name, status: "available", type: "trails",
        ...(protocol ? { send: { protocol, waypoints } } : {}),
        manifest: { type: "trails", auth: {}, metadata: {}, hostConfig: {
            sendWaypoints: optOut, merge: { available: false },
        } },
    });
    const providers = [
        mockPlugin("device", "Waypoint Device", "v2", true),
        mockPlugin("route", "Route Device", "v2", false),
        mockPlugin("legacy", "Legacy Device", "v1", false),
        mockPlugin("other", "Other Plugin"),
    ];
    const otherAccount = { id: "other-account-instance", user: "other-user", plugin_id: "device",
        enabled: false, status: "disabled", config: { host: { sendWaypoints: false } } };
    let record: any;
    const saves: { method: string; body: any }[] = [];
    await mountTrailModalFixture(page, bundle);
    await page.route("**/api/v1/plugin-system/plugins", (route) => route.fulfill({ json: { items: providers } }));
    await page.route((url) => url.pathname.startsWith("/api/v1/plugin-instance"), (route) => {
        const method = route.request().method();
        if (method === "GET") return route.fulfill({ json: { items: record ? [otherAccount, record] : [otherAccount] } });
        const body = route.request().postDataJSON();
        saves.push({ method, body });
        record = { ...body, id: "instance0000001" };
        return route.fulfill({ json: record });
    });
    await page.getByTestId("load").click();
    const dialog = page.locator("dialog[open]");
    const setting = dialog.getByRole("checkbox", { name: "Include waypoints" });
    for (const provider of ["Route Device", "Legacy Device", "Other Plugin"]) {
        await configure(page, provider);
        await expect(setting).toHaveCount(0);
        await page.keyboard.press("Escape");
    }
    await configure(page, "Waypoint Device");
    await expect(dialog.getByRole("heading", { name: "Route sending" })).toBeVisible();
    await expect(setting).toBeChecked();
    await expect(setting).toHaveAccessibleDescription("When enabled, the route’s currently saved waypoint data is sent to this provider each time you send a route.");
    if (optOut) {
        await setting.focus();
        await page.keyboard.press("Space");
        await expect(setting).not.toBeChecked();
    }
    await dialog.getByRole("button", { name: "Save", exact: true }).click();
    await expect(dialog).toHaveCount(0);
    expect(saves[0]).toMatchObject({
        method: "PUT",
        body: { user: "tester", plugin_id: "device", enabled: false, config: { host: { sendWaypoints: !optOut } } },
    });
    expect(saves[0].body.config.plugin).not.toHaveProperty("sendWaypoints");

    await page.getByTestId("load").click();
    await configure(page, "Waypoint Device");
    await expect(setting).toBeChecked({ checked: !optOut });
    await setting.focus();
    await page.keyboard.press("Space");
    await dialog.getByRole("button", { name: "Save", exact: true }).click();
    await expect(dialog).toHaveCount(0);
    expect(saves[1]).toMatchObject({
        method: "POST",
        body: { id: "instance0000001", enabled: false, config: { host: { sendWaypoints: optOut } } },
    });
    await configure(page, "Waypoint Device");
    await expect(setting).toBeChecked({ checked: optOut });
    await page.keyboard.press("Escape");

    // Settings reopened after a change on another device read the server, not the mounted page snapshot.
    record = { ...record, config: { ...record.config, host: { sendWaypoints: !optOut } } };
    await configure(page, "Waypoint Device");
    await expect(setting).toBeChecked({ checked: !optOut });
    expect(saves).toHaveLength(2);
}

async function configure(page: Page, provider = "Waypoint Device") {
    const card = page.getByRole("heading", { name: provider, exact: true }).locator("../../..");
    await card.getByRole("button", { name: "Settings", exact: true }).click();
    const dialog = page.locator("dialog[open]").filter({ has: page.getByRole("heading", { name: `${provider} Settings` }) });
    await expect(dialog).toBeVisible();
    return dialog;
}

type SettingsOptions = { waypoints?: boolean; initial?: unknown; confirmMapping?: boolean; oauth?: boolean; isNew?: boolean };

async function settingsFixture(page: Page, { waypoints = true, initial, confirmMapping, oauth, isNew }: SettingsOptions) {
    const source = {
        id: "instance0000001", user: "tester", plugin_id: "device", enabled: !oauth,
        status: oauth ? "needs_auth" : "configured",
        config: { plugin: { sendWaypoints: true }, host: { sendWaypoints: initial, categoryMapping: confirmMapping ? { hiking: { category: "hiking" } } : {} } },
    };
    let fresh: typeof source = source;
    const saves: any[] = [];
    const reads: string[] = [];
    const oauthStarts: any[] = [];
    const url = `/api/v1/plugin-instance/${source.id}`;
    await mountTrailModalFixture(page, bundle);
    await page.route("**/api/v1/plugin-system/plugins", (route) => route.fulfill({ json: { items: [{
        id: "device", name: "Waypoint Device", status: "available", type: "trails",
        ...(confirmMapping ? { capabilities: ["list_activities.v1"] } : {}),
        send: { protocol: "v2", waypoints },
        manifest: {
            type: "trails", metadata: {},
            auth: oauth ? { contexts: { primary: { type: "oauth2", fields: [] } } } : {},
            hostConfig: { sendWaypoints: true, merge: { available: false } },
            configSchema: [{ key: "label", type: "text", label: "Account label" }],
        },
    }] } }));
    await page.route("**/api/v1/plugin-system/category-remap/preview", (route) =>
        route.fulfill({ json: { count: route.request().postDataJSON().config ? 1 : 0, backfilledSinceMapping: 0 } }));
    await page.route("**/api/v1/plugin-system/oauth/start", (route) => {
        oauthStarts.push(route.request().postDataJSON());
        // End the synthetic OAuth case before any navigation.
        return route.fulfill({ status: 400, json: { message: "Synthetic OAuth stop" } });
    });
    await page.route((u) => u.pathname === "/api/v1/plugin-instance", (route) => {
        if (route.request().method() === "GET") {
            return route.fulfill({ json: { items: isNew && saves.length === 0 ? [] : [fresh] } });
        }
        expect(route.request().method()).toBe("PUT");
        const body = route.request().postDataJSON();
        saves.push(body);
        fresh = { ...body, id: source.id };
        return route.fulfill({ json: fresh });
    });
    await page.route(`**${url}`, (route) => {
        if (route.request().method() === "GET") {
            reads.push(route.request().headers()["cache-control"]);
            return route.fulfill({ json: fresh });
        }
        const body = route.request().postDataJSON();
        saves.push(body);
        fresh = { ...fresh, ...body };
        return route.fulfill({ json: fresh });
    });
    await page.getByTestId("load").click();
    const dialog = await configure(page);
    return { source, saves, reads, oauthStarts, url, dialog, setRemote(value: unknown) {
        fresh = { ...fresh, config: { ...fresh.config, host: { ...fresh.config.host, sendWaypoints: value } } };
    } };
}

for (const [initial, remote] of [
    [true, false], [undefined, true], [true, "true"],
    [undefined, undefined], ["true", "true"], [false, false], [true, true],
] as const) {
    test(`an unrelated settings save preserves the stored ${JSON.stringify(remote)} choice (opened with ${JSON.stringify(initial)})`, async ({ page }) => {
        const { dialog, saves, reads, setRemote } = await settingsFixture(page, { initial });
        const toggle = dialog.getByRole("checkbox", { name: "Include waypoints" });
        await expect(toggle).toBeChecked({ checked: initial === true });
        setRemote(remote);
        await dialog.locator('input[name="label"]').fill("updated label");
        await dialog.getByRole("button", { name: "Save", exact: true }).click();
        await expect(dialog).toHaveCount(0);
        expect(reads).toHaveLength(1);
        expect(saves).toHaveLength(1);
        expect(saves[0].config.plugin.label).toBe("updated label");
        if (typeof remote !== "boolean") expect(saves[0].config.host).not.toHaveProperty("sendWaypoints");
        else expect(saves[0].config.host.sendWaypoints).toBe(remote);
        await configure(page);
        await expect(toggle).toBeChecked({ checked: remote === true });
    });
}

test("reads the choice after the mapping confirmation, not when Save was clicked", async ({ page }) => {
    const { dialog, saves, reads, source, setRemote } = await settingsFixture(page, { initial: true, confirmMapping: true });
    const remaps: unknown[] = [];
    await page.route("**/api/v1/plugin-system/category-remap/apply", (route) => {
        remaps.push(route.request().postDataJSON());
        return route.fulfill({ json: { remapped: 1 } });
    });
    await dialog.getByRole("button", { name: "Remove" }).click();
    await dialog.getByRole("button", { name: "Save", exact: true }).click();
    const confirmation = page.locator("dialog#plugin-category-remap-confirm[open]");
    await expect(confirmation).toBeVisible();
    expect(reads).toEqual([]);
    setRemote(false);
    await confirmation.locator("button[name=delete]").click();
    await expect(dialog).toHaveCount(0);
    expect(saves).toHaveLength(1);
    expect(saves[0].config.host).toMatchObject({ sendWaypoints: false, categoryMapping: { hiking: "" } });
    expect(remaps).toEqual([{ instanceId: source.id }]);
});

test("a failed settings read does not save or carry an approved remap over to a later unrelated save", async ({ page }) => {
    const { dialog, saves, url } = await settingsFixture(page, { initial: true, confirmMapping: true });
    let remaps = 0;
    await page.route("**/api/v1/plugin-system/category-remap/apply", (route) => {
        remaps++;
        return route.fulfill({ json: { remapped: 1 } });
    });
    await page.route(`**${url}`, (route) => route.request().method() === "GET"
        ? route.fulfill({ status: 503, json: {} })
        : route.fallback(), { times: 1 });
    await dialog.getByRole("button", { name: "Remove" }).click();
    await dialog.getByRole("button", { name: "Save", exact: true }).click();
    await page.locator("dialog#plugin-category-remap-confirm[open] button[name=delete]").click();
    await expect.poll(() => page.evaluate(() => (window as any).toasts?.at(-1)?.text))
        .toBe("The current plugin settings could not be loaded. Try opening them again.");
    expect(saves).toEqual([]);
    await expect(dialog).toBeVisible();
    await page.keyboard.press("Escape");
    await configure(page);
    await dialog.locator('input[name="label"]').fill("new label");
    await dialog.getByRole("button", { name: "Save", exact: true }).click();
    await expect(dialog).toHaveCount(0);
    expect(saves).toHaveLength(1);
    expect(remaps).toBe(0);
});

test("saving a now route-only plugin preserves its newer stored choice without displaying the switch", async ({ page }) => {
    const { dialog, saves, setRemote } = await settingsFixture(page, { initial: false, waypoints: false });
    await expect(dialog.getByRole("checkbox", { name: "Include waypoints" })).toHaveCount(0);
    setRemote(true);
    await dialog.getByRole("button", { name: "Save", exact: true }).click();
    await expect(dialog).toHaveCount(0);
    expect(saves[0].config.host.sendWaypoints).toBe(true);
});

test("save and connect preserves a newer untouched choice before starting OAuth", async ({ page }) => {
    const { dialog, saves, oauthStarts, source, setRemote } = await settingsFixture(page, { initial: true, oauth: true });
    setRemote(false);
    await dialog.getByRole("button", { name: "Save & connect" }).click();
    await expect.poll(() => oauthStarts).toEqual([expect.objectContaining({ instanceId: source.id, pluginId: source.plugin_id })]);
    expect(saves[0].config.host.sendWaypoints).toBe(false);
});

test("save and connect stores the new connection default before starting OAuth", async ({ page }) => {
    const { dialog, saves, reads, oauthStarts, source } = await settingsFixture(page, { oauth: true, isNew: true });
    await expect(dialog.getByRole("checkbox", { name: "Include waypoints" })).toBeChecked();
    await dialog.getByRole("button", { name: "Save & connect" }).click();
    await expect.poll(() => oauthStarts).toEqual([expect.objectContaining({ instanceId: source.id, pluginId: source.plugin_id })]);
    expect(saves).toEqual([expect.objectContaining({
        user: "tester", enabled: false, status: "needs_auth",
        config: expect.objectContaining({ host: expect.objectContaining({ sendWaypoints: true }) }),
    })]);
    expect(reads).toEqual([]);
});

test("an account change during the fresh settings read prevents the old save", async ({ page }) => {
    const { dialog, saves, url, source } = await settingsFixture(page, { initial: true });
    let started!: () => void;
    let release!: () => void;
    const read = new Promise<void>((resolve) => { started = resolve; });
    const gate = new Promise<void>((resolve) => { release = resolve; });
    await page.route(`**${url}`, async (route) => {
        if (route.request().method() !== "GET") return route.fallback();
        started();
        await gate;
        await route.fulfill({ json: source });
    });
    try {
        await dialog.getByRole("button", { name: "Save", exact: true }).click();
        await read;
        await page.evaluate(() => (window as any).changeSettingsUser("other-user"));
        await expect(dialog).toHaveCount(0);
        const response = page.waitForResponse((response) => response.url().endsWith(url));
        release();
        await response;
        await page.evaluate(() => new Promise(requestAnimationFrame));
        expect(saves).toEqual([]);
    } finally {
        release();
    }
});
