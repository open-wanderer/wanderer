<script lang="ts">
    import { page } from "$app/state";
    import RadioGroup, {
        type RadioItem,
    } from "#lib/components/base/radio_group.svelte";
    import Search, {
        type SearchItem,
    } from "#lib/components/base/search.svelte";
    import type { NearbyTrailsSource, Settings } from "#lib/models/settings.ts";
    import { settings_update } from "#lib/stores/settings_store.ts";
    import {
        searchLocations,
        type LocationSearchResult,
    } from "#lib/stores/search_store.ts";
    import { getIconForLocation } from "#lib/util/icon_util.ts";
    import {
        devicePosition,
        locationPermission,
        nearbyTrailsSource,
        type LocationPermission,
    } from "#lib/util/geolocation_util.ts";
    import { onMount } from "svelte";
    import { _ } from "svelte-i18n";

    let settings = $derived(page.data.settings as Settings);

    const accoutPrivacyItems: RadioItem[] = [
        {
            text: $_("public"),
            value: "public",
            description: $_("settings-privacy-account-public"),
        },
        {
            text: $_("private"),
            value: "private",
            description: $_("settings-privacy-account-private"),
        },
    ];

    const trailPrivacyItems: RadioItem[] = [
        {
            text: $_("public"),
            value: "public",
            description: $_("settings-privacy-trails-public"),
        },
        {
            text: $_("only-me"),
            value: "private",
            description: $_("settings-privacy-trails-private"),
        },
    ];

    const listPrivacyItems: RadioItem[] = [
        {
            text: $_("public"),
            value: "public",
            description: $_("settings-privacy-lists-public"),
        },
        {
            text: $_("only-me"),
            value: "private",
            description: $_("settings-privacy-lists-private"),
        },
    ];

    const nearbyItems: RadioItem[] = [
        {
            text: $_("off"),
            value: "off",
            description: $_("settings-privacy-nearby-off"),
        },
        {
            text: $_("settings-privacy-nearby-device-title"),
            value: "device",
            description: $_("settings-privacy-nearby-device"),
        },
        {
            text: $_("settings-privacy-nearby-location-title"),
            value: "location",
            description: $_("settings-privacy-nearby-location"),
        },
    ];

    let nearby: NearbyTrailsSource = $derived(nearbyTrailsSource(settings));
    let permission: LocationPermission = $state("prompt");
    let placeQuery = $state("");
    let placeItems: SearchItem[] = $state([]);

    onMount(async () => {
        placeQuery = settings?.location?.name ?? "";
        permission = await locationPermission();
    });

    async function handleNearbySelection(e: RadioItem) {
        const value = e.value as NearbyTrailsSource;
        await settings_update({
            id: settings!.id,
            privacy: {
                ...settings.privacy,
                trails: settings.privacy?.trails ?? "private",
                lists: settings.privacy?.lists ?? "private",
                account: settings.privacy?.account ?? "public",
                nearby: value,
            },
        });
        if (value === "device") {
            // Choosing the device's location is the moment to ask for it.
            try {
                await devicePosition();
            } catch {
                // A refusal shows as the blocked hint below.
            }
            permission = await locationPermission();
        }
    }

    async function searchPlaces(q: string) {
        const r = await searchLocations(q, 5);
        placeItems = r.map((h: LocationSearchResult) => ({
            text: h.name,
            description: h.description,
            value: h,
            icon: getIconForLocation(h),
        }));
    }

    async function handlePlaceClick(item: SearchItem) {
        placeQuery = item.text;
        await settings_update({
            id: settings!.id,
            location: {
                name: item.value.name,
                lat: item.value.lat,
                lon: item.value.lon,
            },
        });
    }

    async function handleAccountSelection(e: RadioItem) {
        await settings_update({
            id: settings!.id,
            privacy: {
                ...settings.privacy,
                trails: settings.privacy?.trails ?? "private",
                lists: settings.privacy?.lists ?? "private",
                account: e.value as "public" | "private",
            },
        });
    }

    async function handleTrailsSelection(e: RadioItem) {
        await settings_update({
            id: settings!.id,
            privacy: {
                ...settings.privacy,
                trails: e.value as "public" | "private",
                lists: settings.privacy?.lists ?? "private",
                account: settings.privacy?.account ?? "public",
            },
        });
    }

    async function handleListsSelection(e: RadioItem) {
        await settings_update({
            id: settings!.id,
            privacy: {
                ...settings.privacy,
                trails: settings.privacy?.trails ?? "private",
                lists: e.value as "public" | "private",
                account: settings.privacy?.account ?? "private",
            },
        });
    }
</script>

<svelte:head>
    <title>{$_("settings")} | wanderer</title>
</svelte:head>
<h2 class="text-2xl font-semibold">{$_("privacy")}</h2>
<hr class="mt-4 mb-6 border-input-border" />

<h4 class="text-xl font-medium mb-4">{$_("account-privacy")}</h4>
<RadioGroup
    name="account"
    items={accoutPrivacyItems}
    selected={settings?.privacy?.account == "private" ? 1 : 0}
    onchange={handleAccountSelection}
></RadioGroup>

<h4 class="text-xl font-medium mt-12 mb-4">
    {$_("trail", { values: { n: 2 } })}
</h4>
<RadioGroup
    name="trails"
    items={trailPrivacyItems}
    selected={settings?.privacy?.trails == "public" ? 0 : 1}
    onchange={handleTrailsSelection}
></RadioGroup>
{#if settings?.privacy?.trails == "public"}
    <p class="mt-4 text-sm text-gray-500">{$_("public-federation-hint")}</p>
{/if}

<h4 class="text-xl font-medium mt-12 mb-4">
    {$_("list", { values: { n: 2 } })}
</h4>
<RadioGroup
    name="lists"
    items={listPrivacyItems}
    selected={settings?.privacy?.lists == "public" ? 0 : 1}
    onchange={handleListsSelection}
></RadioGroup>
{#if settings?.privacy?.lists == "public"}
    <p class="mt-4 text-sm text-gray-500">{$_("public-federation-hint")}</p>
{/if}

<h4 id="nearby" class="text-xl font-medium mt-12 mb-2 scroll-mt-24">{$_("settings-privacy-nearby")}</h4>
<p class="mb-4 text-sm text-gray-500">{$_("settings-privacy-nearby-description")}</p>
<RadioGroup
    name="nearby"
    items={nearbyItems}
    selected={nearbyItems.findIndex((i) => i.value === nearby)}
    onchange={handleNearbySelection}
></RadioGroup>
{#if nearby === "device" && (permission === "denied" || permission === "unsupported")}
    <p class="mt-4 text-sm text-gray-500">
        {$_(
            permission === "denied"
                ? "settings-privacy-nearby-blocked"
                : "settings-privacy-nearby-unsupported",
        )}
    </p>
{/if}
{#if nearby === "location" || (nearby === "device" && permission !== "granted")}
    <div class="mt-4 max-w-md">
        <Search
            items={placeItems}
            placeholder="{$_('settings-privacy-nearby-place')}..."
            clearAfterSelect={false}
            bind:value={placeQuery}
            onupdate={searchPlaces}
            onclick={handlePlaceClick}
        ></Search>
    </div>
{/if}
