<script lang="ts">
    import Modal from "#lib/components/base/modal.svelte";
    import type { PluginProvider } from "#lib/models/plugin_provider.ts";
    import type { TrailSendResult } from "#lib/models/plugin_send.ts";
    import type { Trail } from "#lib/models/trail.ts";
    import { instanceSendWaypoints, plugin_instances_index } from "#lib/stores/plugin_instance_store.ts";
    import { plugins_index, supportsWaypointSend } from "#lib/stores/plugin_store.ts";
    import { theme } from "#lib/stores/theme_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { pluginTitle } from "#lib/util/plugin_i18n.ts";
    import { sendTrailToPlugin, trailSendRequest } from "#lib/util/plugin_send.ts";
    import { onDestroy, onMount, tick } from "svelte";
    import { get } from "svelte/store";
    import { _, locale } from "svelte-i18n";
    import SendResult from "./trail_send_result.svelte";

    let { trail, share }: { trail?: Trail; share?: string } = $props();

    interface Choice {
        plugin: PluginProvider;
        instanceId: string;
        includeWaypoints: boolean;
    }

    interface Feedback {
        context: string;
        plugin: PluginProvider;
        result: TrailSendResult;
        requestedWaypoints: boolean;
        opening: number;
    }

    const uid = $props.id();
    const modalId = `send-modal-${uid}`;
    let modal: Modal;
    let choices = $state<HTMLDivElement>();
    let loading = $state(false);
    let loadFailed = $state(false);
    let scopeChanged = $state(false);
    let sending = $state("");
    let sendingScope = $state.raw<{ context: string; accountRevision: number }>();
    let eligible = $state<Choice[]>();
    let loadScope = $state.raw<{ context: string; accountRevision: number }>();
    let accountRevision = $state(0);
    let loadAttempt = 0;
    let loadingSizeHint = $state<{ context: string; count: number }>();
    let opening = $state(0);
    let destroyed = false;
    let currentTheme = $state<"dark" | "light">("light");
    let feedback = $state<Feedback[]>([]);
    let context = $derived(JSON.stringify([$currentUser?.id, trail?.id, share]));
    let scope = $derived({ context, accountRevision });
    let choicesStale = $derived(loadScope !== undefined && loadScope !== scope);
    let notices = $derived(feedback.filter((item) => item.context === context));
    let currentChoices = $derived(loadScope === scope ? eligible : undefined);
    let visibleChoices = $derived(currentChoices ?? []);
    let sizingCount = $derived(loading && !choicesStale
        ? (loadingSizeHint?.context === context ? loadingSizeHint.count : 1)
        : visibleChoices.length);
    // Keep room for warnings and results without stretching the provider tile.
    let maxWidth = $derived(
        sizingCount === 1 ? (scopeChanged || notices.length ? "max-w-md" : "max-w-64") :
        sizingCount === 2 ? "max-w-80" :
        sizingCount === 3 ? "max-w-md" : "max-w-xl",
    );

    // Display names only. The server reads the current saved waypoint records.
    let waypointNames = $derived(new Map(
        (trail?.expand?.waypoints_via_trail ?? []).flatMap(({ id, name }) => id && name?.trim() ? [[id, name] as const] : []),
    ));

    onMount(() => {
        currentTheme = document.documentElement.classList.contains("dark") ? "dark" : "light";
        const unsubscribeTheme = theme.subscribe((value) => { currentTheme = value; });
        let account = get(currentUser)?.id;
        const unsubscribeUser = currentUser.subscribe((user) => {
            if (user?.id === account) return;
            account = user?.id;
            accountRevision++;
            feedback = [];
            eligible = undefined;
            loadingSizeHint = undefined;
        });
        return () => { unsubscribeTheme(); unsubscribeUser(); };
    });
    onDestroy(() => { destroyed = true; });

    function isOpen() {
        return choices?.closest("dialog")?.open === true;
    }

    function focusFeedback(pluginId: string) {
        if (isOpen()) document.getElementById(feedbackId(pluginId))?.focus();
    }

    function feedbackId(pluginId: string) {
        return `${modalId}-feedback-${pluginId}`;
    }

    export async function openModal() {
        if (isOpen()) return;
        opening++;
        modal.openModal();
        const notice = notices.at(-1);
        if (notice) focusFeedback(notice.plugin.id);
        await loadEligible();
    }

    function uncachedFetch(url: RequestInfo | URL, options?: RequestInit) {
        return fetch(url, { ...options, cache: "no-store" });
    }

    async function readChoices(userId: string | undefined): Promise<Choice[]> {
        if (!userId) return [];
        const [plugins, instances] = await Promise.all([
            plugins_index(uncachedFetch),
            plugin_instances_index(uncachedFetch),
        ]);
        return plugins.flatMap((plugin) => {
            if (plugin.status !== "available" || !plugin.send) return [];
            const instance = instances.find((item) =>
                item.user === userId && item.plugin_id === plugin.id && item.enabled === true,
            );
            if (!instance?.id) return [];
            return [{
                plugin,
                instanceId: instance.id,
                includeWaypoints: supportsWaypointSend(plugin) &&
                    instanceSendWaypoints(instance, userId, plugin.id) === true,
            }];
        });
    }

    async function loadEligible() {
        const attempt = ++loadAttempt;
        const startedIn = opening;
        const startedScope = scope;
        const startedFor = startedScope.context;
        const account = get(currentUser)?.id;
        const currentLoad = () => !destroyed && attempt === loadAttempt && startedIn === opening;
        // Reuse only the size for this context, never the previous choices.
        if (currentChoices !== undefined) loadingSizeHint = { context: startedFor, count: currentChoices.length };
        else if (loadingSizeHint?.context !== startedFor) loadingSizeHint = undefined;
        loadScope = startedScope;
        loading = true;
        loadFailed = false;
        scopeChanged = false;
        eligible = undefined;
        try {
            const fresh = await readChoices(account);
            if (!currentLoad() || startedScope !== scope) return;
            eligible = fresh;
        } catch {
            if (currentLoad() && startedScope === scope) loadFailed = true;
        } finally {
            if (currentLoad()) loading = false;
        }
    }

    function pluginLogo(plugin: PluginProvider): string | undefined {
        return currentTheme === "dark" && plugin.iconDark ? plugin.iconDark : plugin.icon;
    }

    function isBlocked(pluginId: string) {
        return notices.some((item) => item.plugin.id === pluginId &&
            (item.result.status === "partial" || item.result.status === "unknown" ||
                (item.result.status === "complete" && item.opening === opening)));
    }

    function showResultToast(result: TrailSendResult, clean: boolean, requestedWaypoints: boolean) {
        const translate = get(_);
        if (clean) {
            show_toast({ type: "success", icon: "check", text: translate("trail-send-success-previous") });
        } else if (result.status === "failed") {
            show_toast({ type: "error", icon: "close", text: translate("trail-send-fallback-failed") }, 9000);
        } else {
            const key = result.status !== "complete" ? `trail-send-fallback-${result.status}` :
                requestedWaypoints && result.waypointCounts.requested === 0 ?
                    "trail-send-fallback-no-waypoints" : "trail-send-fallback-warning";
            show_toast({ type: "warning", icon: "triangle-exclamation", text: translate(key) }, 9000);
        }
    }

    async function send(choice: Choice, button: HTMLButtonElement) {
        const { plugin } = choice;
        const trailId = trail?.id;
        const account = get(currentUser)?.id;
        if (destroyed || !account || !trailId || !isOpen() || sending || loading ||
            currentChoices === undefined || isBlocked(plugin.id)) return;
        const startedIn = opening;
        const startedScope = scope;
        const startedFor = startedScope.context;
        const originalName = trail?.name?.trim();
        const shareToken = share;
        // An issued send may outlive this modal, but must not outlive its account.
        let accountChanged = false;
        const unsubscribeAccount = currentUser.subscribe((user) => { if (user?.id !== account) accountChanged = true; });
        const stillChoosing = () => !destroyed && !accountChanged && isOpen() &&
            startedIn === opening && startedScope === scope;
        sending = plugin.id;
        sendingScope = startedScope;
        scopeChanged = false;
        try {
            // A different tab/device might have changed the opt-in since opening.
            // Refresh the choices but never silently send with a different scope.
            let fresh: Choice[];
            try {
                fresh = await readChoices(account);
            } catch {
                if (stillChoosing()) {
                    loadFailed = true;
                    eligible = undefined;
                }
                return;
            }
            if (!stillChoosing()) return;
            eligible = fresh;
            const current = fresh.find((item) => item.plugin.id === plugin.id);
            if (!current || current.instanceId !== choice.instanceId ||
                current.includeWaypoints !== choice.includeWaypoints ||
                current.plugin.send?.protocol !== plugin.send?.protocol) {
                scopeChanged = true;
                return;
            }

            const request = trailSendRequest(current.plugin, trailId, shareToken, current.includeWaypoints);
            const result = await sendTrailToPlugin(request);
            if (accountChanged) return;
            const requestedWaypoints = request.includeWaypoints === true;
            const clean = result.status === "complete" && !result.warnings.length && !result.route.reason &&
                !result.waypointResults.some((item) => item.reason) &&
                (!requestedWaypoints || result.waypointCounts.requested > 0);
            if (destroyed) {
                showResultToast(result, clean, requestedWaypoints);
                return;
            }
            feedback = feedback.filter((item) => item.context !== startedFor || item.plugin.id !== plugin.id);
            if (clean) {
                if (startedFor === context && shareToken === share) {
                    show_toast({ type: "success", icon: "check", text: $_("trail-sent") });
                    if (isOpen()) modal.closeModal();
                } else {
                    show_toast({ type: "success", icon: "check", text: originalName
                        ? $_("trail-send-success-named", { values: { trail: originalName } })
                        : $_("trail-send-success-previous") });
                }
            } else {
                feedback.push({ context: startedFor, plugin, result, requestedWaypoints, opening });
                if (!isOpen() || startedFor !== context) showResultToast(result, false, requestedWaypoints);
                await tick();
                if (stillChoosing() && document.activeElement === button) focusFeedback(plugin.id);
            }
        } finally {
            unsubscribeAccount();
            if (!destroyed) sending = "";
        }
    }
</script>

<Modal id={modalId} title={$_("send-to")} size="w-[calc(100%_-_2rem)] {maxWidth}" bind:this={modal}>
    {#snippet content()}
        <div class="space-y-4" bind:this={choices} role="group" aria-label={$_("send-to")}>
            {#if scopeChanged && !choicesStale}
                <p role="status" class="text-sm">{$_("trail-send-scope-changed")}</p>
            {/if}
            {#if choicesStale}
                <p role="status">{$_("trail-send-choices-stale")}</p>
                <button type="button" class="btn-secondary" onclick={loadEligible}>{$_("trail-send-reload")}</button>
            {:else if loading}
                <div class="flex justify-center p-4" role="status">
                    <div class="spinner" aria-hidden="true"></div>
                    <span class="sr-only">{$_("trail-send-loading")}</span>
                </div>
            {:else if loadFailed}
                <p role="alert">{$_("trail-send-load-failed")}</p>
                <button type="button" class="btn-secondary" onclick={loadEligible}>{$_("trail-send-reload")}</button>
            {:else if visibleChoices.length === 0}
                <p class="text-sm text-secondary">{$_("no-send-plugins")}</p>
                <a class="btn-secondary inline-block" href="/settings/plugins">{$_("plugins")}</a>
            {:else}
                <div class="grid grid-cols-[repeat(auto-fit,minmax(min(7.5rem,100%),1fr))] justify-items-center gap-3">
                    {#each visibleChoices as choice (choice.plugin.id)}
                        {@const plugin = choice.plugin}
                        {@const name = pluginTitle(plugin, $locale)}
                        {@const blocked = isBlocked(plugin.id)}
                        <button
                            type="button"
                            class="btn-secondary flex min-h-20 w-full min-w-0 max-w-44 flex-col items-center gap-1 px-2! py-3! text-center aria-disabled:cursor-not-allowed aria-disabled:opacity-65"
                            aria-disabled={!!sending || blocked}
                            aria-describedby={blocked ? `${feedbackId(plugin.id)}-details` : undefined}
                            onclick={(event) => send(choice, event.currentTarget)}
                        >
                            {#if sending === plugin.id && sendingScope === scope}
                                <span class="spinner" aria-hidden="true"></span>
                            {:else if pluginLogo(plugin)}
                                <img class="h-9 max-w-24 object-contain" src={pluginLogo(plugin)} alt="" />
                            {/if}
                            <span class="w-full break-words">{name}</span>
                        </button>
                    {/each}
                </div>
                {#if sending && sendingScope !== scope}
                    <p role="status" class="text-sm">{$_("trail-send-wait-until-available")}</p>
                {/if}
            {/if}
            {#if sending && sendingScope === scope}
                <p role="status" class="text-sm">{$_("trail-send-sending")}</p>
            {/if}
            {#each notices as notice (notice.plugin.id)}
                <SendResult
                    id={feedbackId(notice.plugin.id)}
                    result={notice.result}
                    pluginName={pluginTitle(notice.plugin, $locale)}
                    requestedWaypoints={notice.requestedWaypoints}
                    {waypointNames}
                />
            {/each}
        </div>
    {/snippet}
    {#snippet footer({ closeModal })}
        <button type="button" class="btn-secondary" onclick={closeModal}>{$_(notices.length || sending ? "close" : "cancel")}</button>
    {/snippet}
</Modal>
