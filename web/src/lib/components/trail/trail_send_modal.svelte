<script lang="ts">
    import Modal from "#lib/components/base/modal.svelte";
    import type { PluginProvider } from "#lib/models/plugin_provider.ts";
    import type { TrailSendResult } from "#lib/models/plugin_send.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { plugin_instances_index } from "#lib/stores/plugin_instance_store.ts";
    import { plugins_index } from "#lib/stores/plugin_store.ts";
    import { theme } from "#lib/stores/theme_store.ts";
    import { pluginTitle } from "#lib/util/plugin_i18n.ts";
    import { sendTrailToPlugin, trailSendRequest } from "#lib/util/plugin_send.ts";
    import { onMount } from "svelte";
    import { _, locale } from "svelte-i18n";
    import SendResult from "./trail_send_result.svelte";

    interface Props {
        trail?: Trail;
        share?: string;
    }

    let { trail, share }: Props = $props();

    const uid = $props.id();
    const modalId = `send-modal-${uid}`;
    let modal: Modal;
    let loading = $state(false);
    let loadFailed = $state(false);
    let sending = $state("");
    let eligible: PluginProvider[] = $state([]);
    let currentTheme = $state<"dark" | "light">("light");
    let includeWaypoints = $state<Record<string, boolean>>({});
    let attempt = $state<{ trailId: string; plugin: PluginProvider; result: TrailSendResult }>();
    let receipt = $derived(attempt?.trailId === trail?.id ? attempt : undefined);

    // Names are only for display. The backend reads the current waypoint
    // records and determines what is sent, even when a card has no expansion.
    let waypointNames = $derived(new Map(
        (trail?.expand?.waypoints_via_trail ?? []).flatMap(({ id, name }) => id && name ? [[id, name] as const] : []),
    ));

    onMount(() => {
        currentTheme = document.documentElement.classList.contains("dark") ? "dark" : "light";
        return theme.subscribe((value) => {
            currentTheme = value;
        });
    });

    export async function openModal() {
        modal.openModal();
        // Closing the dialog does not cancel a send or dismiss its receipt.
        if (!receipt && !sending) await loadEligible();
    }

    async function loadEligible() {
        if (loading) return;
        loading = true;
        loadFailed = false;
        eligible = [];
        includeWaypoints = {};
        try {
            const [plugins, instances] = await Promise.all([
                plugins_index(),
                plugin_instances_index(),
            ]);
            const enabledProviders = new Set(instances.filter((a) => a.enabled).map((a) => a.plugin_id));
            eligible = plugins.filter((p) => p.status === "available" && p.send && enabledProviders.has(p.id));
        } catch {
            loadFailed = true;
        } finally {
            loading = false;
        }
    }

    function pluginLogo(plugin: PluginProvider): string | undefined {
        return currentTheme === "dark" && plugin.iconDark ? plugin.iconDark : plugin.icon;
    }

    async function send(plugin: PluginProvider) {
        const trailId = trail?.id;
        if (!trailId || sending || receipt) return;
        sending = plugin.id;
        const result = await sendTrailToPlugin(trailSendRequest(plugin, trailId, share, includeWaypoints[plugin.id]));
        attempt = { trailId, plugin, result };
        sending = "";
    }

    async function backToSelection() {
        if (receipt?.result.status !== "failed") return;
        attempt = undefined;
        await loadEligible();
    }
</script>

<Modal id={modalId} title={$_("send-to")} size="md:min-w-sm max-w-xl" bind:this={modal}>
    {#snippet content()}
        {#if receipt}
            <SendResult result={receipt.result} pluginName={pluginTitle(receipt.plugin, $locale)} {waypointNames} />
        {:else if loading}
            <div class="flex justify-center p-4">
                <div class="spinner light:spinner-dark"></div>
            </div>
        {:else if loadFailed}
            <p role="alert">{$_("trail-send-load-failed")}</p>
            <button type="button" class="btn-secondary" onclick={loadEligible}>{$_("trail-send-reload")}</button>
        {:else if eligible.length === 0}
            <p class="text-sm text-gray-500">{$_("no-send-plugins")}</p>
            <a class="btn-secondary mt-4 inline-block" href="/settings/plugins">{$_("plugins")}</a>
        {:else}
            <div class="space-y-4">
                {#each eligible as plugin (plugin.id)}
                    <div class="flex flex-wrap items-center gap-4">
                        <button type="button" class="btn-secondary flex items-center gap-3" disabled={!!sending} onclick={() => send(plugin)}>
                            {#if sending === plugin.id}
                                <div class="spinner light:spinner-dark" aria-hidden="true"></div>
                            {:else if pluginLogo(plugin)}
                                <img class="h-12 max-w-24 object-contain" src={pluginLogo(plugin)} alt="" />
                            {/if}
                            <span>
                                {pluginTitle(plugin, $locale)}
                                <span class="block text-xs font-normal">
                                    {$_(includeWaypoints[plugin.id] ? "trail-send-include-waypoints" : "trail-send-route-only")}
                                </span>
                            </span>
                        </button>
                        {#if plugin.send?.waypoints}
                            <label class="flex items-center gap-2">
                                <input type="checkbox" bind:checked={includeWaypoints[plugin.id]} disabled={!!sending} />
                                {$_("trail-send-include-waypoints")}
                            </label>
                        {/if}
                    </div>
                {/each}
            </div>
            {#if sending}
                <p role="status" class="text-sm">{$_("trail-send-sending")}</p>
            {/if}
        {/if}
    {/snippet}
    {#snippet footer({ closeModal })}
        <div class="flex flex-wrap items-center gap-4">
            <button type="button" class="btn-secondary" onclick={closeModal}>{$_(receipt || sending ? "close" : "cancel")}</button>
            {#if receipt?.result.status === "failed"}
                <button type="button" class="btn-secondary" onclick={backToSelection}>{$_("trail-send-back")}</button>
            {/if}
        </div>
    {/snippet}
</Modal>
