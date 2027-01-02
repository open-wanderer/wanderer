<script lang="ts">
    import { onDestroy, tick } from "svelte";
    import { _ } from "svelte-i18n";
    import Select from "../base/select.svelte";
    import type { TableViews } from "#lib/stores/trail_table_views.svelte.ts";

    let { model }: { model: TableViews } = $props();
    let mode = $state<"create" | "rename" | "delete" | "switch">();
    let name = $state("");
    let target = "";
    const id = $props.id();
    let selector: Select;
    let editor = $state<HTMLInputElement>();
    let cancelButton = $state<HTMLButtonElement>();
    let copyButton = $state<HTMLButtonElement>();
    let reloadButton = $state<HTMLButtonElement>();
    const current = $derived(model.active);
    const recovery = $derived(model.detached || model.problem === "conflict");
    const accountChanged = $derived(model.stale);
    onDestroy(() => model.cancelSwitch());
    let selected = $derived(model.detached ? "draft" : current?.id ?? "");
    const items = $derived([
        ...(model.detached ? [{ value: "draft", text: `${current ? current.name + " · " : ""}${$_("table-unsaved")}` }] : []),
        { value: "", text: $_("table-unnamed") },
        ...model.views.map(view => ({ value: view.id, text: view.name })),
    ]);
    const invalidName = $derived([...name.trim()].length > 100 ||
        model.views.some(v => v.name === name.trim() && (mode !== "rename" || v.id !== current?.id)));

    function focusView() {
        if (accountChanged) reloadButton?.focus();
        else if (model.detached) copyButton?.focus();
        else selector?.focus();
    }

    async function edit(action: typeof mode, initial = "") {
        if (mode === "switch") model.cancelSwitch();
        mode = action;
        name = initial;
        await tick();
        if (editor) { editor.focus(); editor.select(); }
        else if (cancelButton) cancelButton.focus();
        else focusView();
    }

    // Disabling the fieldset during a write can move focus to the body.
    // Leave it alone if the user moved to a different control meanwhile.
    async function save(button: HTMLButtonElement) {
        await model.save();
        await tick();
        if (document.activeElement !== document.body && document.activeElement !== button) return;
        if (button.isConnected && button.matches(":enabled")) button.focus();
        else focusView();
    }

    async function choose(value: string) {
        model.cancelSwitch();
        target = value;
        selected = current?.id ?? "";
        if (model.dirty) edit("switch");
        else {
            await model.select(target);
            await tick();
            if (document.activeElement === document.body) focusView();
        }
    }

    async function finish(ok: boolean, fallback?: HTMLElement) {
        await tick();
        const restore = document.activeElement === document.body;
        if (ok || model.problem === "target" || model.problem === "missing" || accountChanged) {
            mode = undefined;
            await tick();
            if (document.activeElement === document.body) focusView();
        } else if (restore) {
            if (fallback?.isConnected) fallback.focus();
            else (editor ?? cancelButton ?? retryButton ?? selector)?.focus();
        }
    }

    let retryButton = $state<HTMLButtonElement>();
    async function submit() {
        if (!name.trim() || invalidName || model.busy) return;
        const ok = mode === "rename" && current
            ? await model.rename(name.trim())
            : await model.create(name.trim());
        await finish(ok, editor);
    }

    async function switchView(save: boolean) {
        if (save && (!await model.save() || model.dirty)) return finish(false, cancelButton);
        await finish(await model.select(target), cancelButton);
    }
</script>

<section class="views border-b border-input-border" aria-label={$_("table-views")}>
    <div class="mb-1 flex min-h-8 flex-wrap items-center justify-between gap-x-1">
        <label for={id} class="text-sm">{$_("table-views")}</label>
        <fieldset class="ms-auto flex" disabled={model.busy || accountChanged}>
            {#if (model.canSaveAs && (!mode || mode === "switch")) || (recovery && mode !== "create")}
                <button type="button" bind:this={copyButton} class="btn-icon" title={$_("table-save-as")} aria-label={$_("table-save-as")} onclick={() => edit("create")}>
                    <i class="fa fa-plus" aria-hidden="true"></i>
                </button>
            {/if}
            {#if current && !mode && !model.detached}
                <button type="button" class="btn-icon" title={$_("save")} aria-label={$_("save")}
                    disabled={!model.dirty} onclick={event => save(event.currentTarget)}>
                    <i class="fa fa-save" aria-hidden="true"></i>
                </button>
                <button type="button" class="btn-icon" title={$_("table-rename")} aria-label={$_("table-rename")} onclick={() => edit("rename", current.name)}>
                    <i class="fa fa-pen" aria-hidden="true"></i>
                </button>
                <button type="button" class="btn-icon hover:text-red-500" title={$_("delete")} aria-label={$_("delete")} onclick={() => edit("delete")}>
                    <i class="fa fa-trash" aria-hidden="true"></i>
                </button>
            {/if}
        </fieldset>
    </div>
    <Select bind:this={selector} {id} {items} fullWidth
        disabled={model.busy || !!mode || model.detached || accountChanged} bind:value={selected} onchange={choose} />
    {#if model.busy}<p role="status">{$_("loading")}</p>{/if}
    {#if model.switchInterrupted}<p role="status">{$_("table-switch-interrupted")}</p>{/if}
    {#if model.problem}
        <p role="alert">{$_(`table-view-${model.problem}`)}</p>
        {#if accountChanged}
            <button type="button" bind:this={reloadButton} onclick={() => window.location.reload()}>{$_("trail-send-reload")}</button>
        {:else if model.detached && !mode}
            <button type="button" disabled={model.busy} onclick={async () => finish(await model.select(""))}>
                {$_("table-discard")}
            </button>
        {:else if model.problem === "load"}
            <button type="button" disabled={model.busy} bind:this={retryButton}
                onclick={async () => finish(await model.retry(), retryButton)}>{$_("trail-search-retry")}</button>
        {:else if model.problem === "conflict"}
            <button type="button" disabled={model.busy} onclick={async () => finish(await model.load(true), editor ?? cancelButton)}>
                {$_("trail-send-reload")}
            </button>
        {/if}
    {/if}
    <fieldset disabled={model.busy}>
        {#if mode === "create" || mode === "rename"}
            <form onsubmit={event => { event.preventDefault(); submit(); }}>
                <label>{mode === "rename" ? $_("table-rename") : $_("table-save-as")}
                    <input bind:this={editor} bind:value={name} required
                        class="border border-input-border rounded-lg" aria-invalid={invalidName} />
                </label>
                {#if invalidName}<p role="alert">{$_("table-view-invalid")}</p>{/if}
                <button type="submit" disabled={!name.trim() || invalidName}>{$_("save")}</button>
                <button type="button" onclick={() => edit(undefined)}>{$_("cancel")}</button>
            </form>
        {:else if mode}
            <p>{mode === "switch" ? $_("table-switch") : $_("table-delete")}</p>
            {#if mode === "switch"}
                <button type="button" onclick={() => switchView(true)}>{$_("save")}</button>
                <button type="button" onclick={() => switchView(false)}>{$_("table-discard")}</button>
            {:else}
                <button type="button" onclick={async () => finish(await model.remove(), cancelButton)}>{$_("delete")}</button>
            {/if}
            <button type="button" bind:this={cancelButton} onclick={() => edit(undefined)}>{$_("cancel")}</button>
        {/if}
    </fieldset>
</section>

<style>
    .views { font-size: .8rem; padding: 0 .45rem .45rem; margin-bottom: .35rem; overflow-wrap: anywhere; }
    .btn-icon { font-size: inherit; }
    label { display: block; font-weight: 500; }
    input { display: block; width: 100%; padding: .45rem; margin: .25rem 0; font-weight: 400; }
    button:not(.btn-icon) { min-width: 2.25rem; min-height: 2.25rem; padding: .35rem; border-radius: .45rem; }
    button:not(.btn-icon):enabled:hover { background: rgb(var(--secondary-hover)); }
    button:enabled { cursor: pointer; }
    button:disabled { opacity: .4; cursor: default; }
    button:not(.btn-icon):focus-visible { outline: 2px solid rgb(var(--input-border-focus)); }
    p { margin-block: .35rem; }
</style>
