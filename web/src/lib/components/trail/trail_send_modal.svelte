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
    import { onMount, tick } from "svelte";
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
    let resultView = $state<SendResult>();
    let choices = $state<HTMLDivElement>();
    let loading = $state(false);
    let loadFailed = $state(false);
    let sending = $state("");
    let eligible: PluginProvider[] = $state([]);
    let currentTheme = $state<"dark" | "light">("light");
    let includeWaypoints = $state<Record<string, boolean>>({});
    let attempt = $state<{ trailId: string; plugin: PluginProvider; result: TrailSendResult; requestedWaypoints: boolean }>();
    let receipt = $derived(attempt?.trailId === trail?.id ? attempt : undefined);

    // Names are only for display. The backend reads the current waypoint
    // records and determines what is sent, even when a card has no expansion.
    let waypointNames = $derived(new Map(
        (trail?.expand?.waypoints_via_trail ?? []).flatMap(({ id, name }) => id && name?.trim() ? [[id, name] as const] : []),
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
        if (receipt) resultView?.focusIfOpen();
        else if (!sending) await loadEligible();
    }

    async function loadEligible(keepSelection = false) {
        if (loading) return;
        loading = true;
        loadFailed = false;
        eligible = [];
        if (!keepSelection) includeWaypoints = {};
        try {
            const [plugins, instances] = await Promise.all([
                plugins_index(),
                plugin_instances_index(),
            ]);
            const enabledProviders = new Set(instances.filter((a) => a.enabled).map((a) => a.plugin_id));
            eligible = plugins.filter((p) => p.status === "available" && p.send && enabledProviders.has(p.id));
            includeWaypoints = Object.fromEntries(
                eligible.filter((p) => p.send?.waypoints).map((p) => [p.id, includeWaypoints[p.id] === true]),
            );
        } catch {
            loadFailed = true;
        } finally {
            loading = false;
        }
    }

    function pluginLogo(plugin: PluginProvider): string | undefined {
        return currentTheme === "dark" && plugin.iconDark ? plugin.iconDark : plugin.icon;
    }

    function scopeKey(plugin: PluginProvider): string {
        if (plugin.send?.protocol === "v1") return "trail-send-legacy-gpx";
        return includeWaypoints[plugin.id] === true ? "trail-send-include-waypoints" : "trail-send-route-only";
    }

    async function send(plugin: PluginProvider) {
        const trailId = trail?.id;
        if (!trailId || sending || receipt) return;
        sending = plugin.id;
        const request = trailSendRequest(plugin, trailId, share, includeWaypoints[plugin.id] === true);
        const result = await sendTrailToPlugin(request);
        attempt = { trailId, plugin, result, requestedWaypoints: request.includeWaypoints === true };
        sending = "";
    }

    async function backToSelection() {
        const status = receipt?.result.status;
        if (status !== "failed" && status !== "complete") return;
        attempt = undefined;
        await loadEligible(status === "failed");
        await tick();
        if (choices?.closest("dialog")?.open) {
            const first = choices.querySelector<HTMLElement>("input:not(:disabled), button:not(:disabled), a[href]");
            (first ?? choices).focus();
        }
    }
</script>

{#snippet pluginChoices()}
    {#if loading}
        <div class="flex justify-center p-4" role="status">
            <div class="spinner light:spinner-dark" aria-hidden="true"></div>
            <span class="sr-only">{$_("trail-send-loading")}</span>
        </div>
    {:else if loadFailed}
        <p role="alert">{$_("trail-send-load-failed")}</p>
        <button type="button" class="btn-secondary" onclick={() => loadEligible(true)}>{$_("trail-send-reload")}</button>
    {:else if eligible.length === 0}
        <p class="text-sm text-gray-500">{$_("no-send-plugins")}</p>
        <a class="btn-secondary mt-4 inline-block" href="/settings/plugins">{$_("plugins")}</a>
    {:else}
        <div class="space-y-4">
            {#each eligible as plugin (plugin.id)}
                {@const name = pluginTitle(plugin, $locale)}
                <div class="flex flex-wrap items-center gap-4">
                    {#if plugin.send?.waypoints}
                        <label class="flex items-center gap-2">
                            <input
                                type="checkbox"
                                bind:checked={includeWaypoints[plugin.id]}
                                disabled={!!sending}
                                aria-label={$_("trail-send-include-waypoints-for", { values: { plugin: name } })}
                            />
                            {$_("trail-send-include-waypoints")}
                        </label>
                    {/if}
                    <button type="button" class="btn-secondary flex items-center gap-3" disabled={!!sending} onclick={() => send(plugin)}>
                        {#if sending === plugin.id}
                            <div class="spinner light:spinner-dark" aria-hidden="true"></div>
                        {:else if pluginLogo(plugin)}
                            <img class="h-12 max-w-24 object-contain" src={pluginLogo(plugin)} alt="" />
                        {/if}
                        <span>
                            {name}
                            <span class="block text-xs font-normal">{$_(scopeKey(plugin))}</span>
                        </span>
                    </button>
                </div>
            {/each}
        </div>
        {#if sending}
            <p role="status" class="text-sm">{$_("trail-send-sending")}</p>
        {/if}
    {/if}
{/snippet}

<Modal id={modalId} title={$_("send-to")} size="md:min-w-sm max-w-xl" bind:this={modal}>
    {#snippet content()}
        {#if receipt}
            <SendResult
                bind:this={resultView}
                result={receipt.result}
                pluginName={pluginTitle(receipt.plugin, $locale)}
                requestedWaypoints={receipt.requestedWaypoints}
                {waypointNames}
            />
        {:else}
            <div class="space-y-4" bind:this={choices} role="group" tabindex="-1" aria-label={$_("send-to")} aria-busy={loading}>
                {@render pluginChoices()}
            </div>
        {/if}
    {/snippet}
    {#snippet footer({ closeModal })}
        <div class="flex flex-wrap items-center gap-4">
            <button type="button" class="btn-secondary" onclick={closeModal}>{$_(receipt || sending ? "close" : "cancel")}</button>
            {#if receipt?.result.status === "failed" || receipt?.result.status === "complete"}
                <button type="button" class="btn-secondary" onclick={backToSelection}>
                    {$_(receipt.result.status === "complete" ? "trail-send-new-transfer" : "trail-send-back")}
                </button>
            {/if}
        </div>
    {/snippet}
</Modal>
