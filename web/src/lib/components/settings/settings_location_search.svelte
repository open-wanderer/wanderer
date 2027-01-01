<script lang="ts">
    import Search, {
        type SearchItem,
    } from "#lib/components/base/search.svelte";
    import type { Settings } from "#lib/models/settings.ts";
    import {
        searchLocations,
        type LocationSearchResult,
    } from "#lib/stores/search_store.ts";
    import { settings_update } from "#lib/stores/settings_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { getIconForLocation } from "#lib/util/icon_util.ts";
    import { untrack } from "svelte";
    import { _ } from "svelte-i18n";

    interface Props {
        settings: Settings;
        placeholder: string;
    }

    let { settings, placeholder }: Props = $props();

    let query = $state(untrack(() => settings?.location?.name ?? ""));
    let items: SearchItem[] = $state([]);

    async function search(q: string) {
        const r = await searchLocations(q, 5);
        items = r.map((h: LocationSearchResult) => ({
            text: h.name,
            description: h.description,
            value: h,
            icon: getIconForLocation(h),
        }));
    }

    async function select(item: SearchItem) {
        query = item.text;
        try {
            await settings_update({
                id: settings.id,
                location: {
                    name: item.value.name,
                    lat: item.value.lat,
                    lon: item.value.lon,
                },
            });
        } catch (e) {
            query = settings?.location?.name ?? "";
            show_toast({
                type: "error",
                icon: "close",
                text: $_("error-saving-settings"),
            });
            console.error(e);
        }
    }
</script>

<Search
    {items}
    placeholder="{placeholder}..."
    ariaLabel={placeholder}
    clearAfterSelect={false}
    bind:value={query}
    onupdate={search}
    onclick={select}
></Search>
