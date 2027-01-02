<script lang="ts">
    import { tick } from "svelte";
    import { _ } from "svelte-i18n";
    import type { TableViews } from "#lib/stores/trail_table_views.svelte.ts";

    let { model }: { model: TableViews } = $props();
    let mode = $state<"create" | "rename" | "delete" | "switch">();
    let name = $state("");
    let target = "";
    let selector: HTMLSelectElement;
    let editor = $state<HTMLInputElement>();
    let cancelButton = $state<HTMLButtonElement>();
    const current = $derived(model.active);
    const duplicate = $derived(model.views.some(v => v.name === name.trim() && (mode !== "rename" || v.id !== current?.id)));

    async function edit(action: typeof mode, initial = "") {
        if (mode === "switch") model.cancelSwitch();
        mode = action;
        name = initial;
        await tick();
        if (editor) { editor.focus(); editor.select(); }
        else (cancelButton ?? selector)?.focus();
    }

    // Disabling the fieldset during a write can move focus to the body.
    // Leave it alone if the user moved to a different control meanwhile.
    async function write(button: HTMLButtonElement, result: Promise<boolean> | false) {
        await result;
        await tick();
        if (!button.isConnected || (document.activeElement !== document.body && document.activeElement !== button)) return;
        if (button.matches(":enabled")) button.focus();
        else selector?.focus();
    }

    async function choose() {
        target = selector.value;
        selector.value = current?.id ?? "";
        if (model.dirty) edit("switch");
        else {
            await model.select(target);
            await tick();
            if (document.activeElement === document.body) selector?.focus();
        }
    }

    function copyName(original: string) {
        let n = 2;
        const base = original.slice(0, 90);
        while (model.views.some(view => view.name === `${base} (${n})`)) n++;
        return `${base} (${n})`;
    }

    async function submit() {
        if (!name.trim() || duplicate || model.busy) return;
        const ok = mode === "rename" && current
            ? await model.metadata(name.trim(), current.is_default)
            : await model.create(name.trim());
        if (ok) edit(undefined);
    }

    async function switchView(save: boolean) {
        if (save && (!await model.save() || model.dirty)) return;
        if (await model.select(target)) edit(undefined);
    }
</script>

<section class="views border-b border-input-border" aria-label={$_("table-views")}>
    <label>
        <span>{$_("table-views")}</span>
        <select bind:this={selector} disabled={model.busy || !!mode} value={current?.id ?? ""} onchange={choose}
            class="bg-menu-background border border-input-border rounded-lg">
            <option value="">{$_("table-unnamed")}</option>
            {#each model.views as view (view.id)}
                <option value={view.id}>{view.is_default ? "★ " : ""}{view.name}</option>
            {/each}
        </select>
    </label>
    {#if model.busy}<p role="status">{$_("loading")}</p>
    {:else if model.dirty}<p role="status">{$_("table-unsaved")}</p>{/if}
    {#if model.switchInterrupted}<p role="status">{$_("table-switch-interrupted")}</p>{/if}
    {#if model.problem}
        <p role="alert">{$_(`table-view-${model.problem}`)}</p>
        {#if model.problem === "load"}
            <button type="button" disabled={model.busy} onclick={async () => { if (await model.retry()) edit(undefined); }}>{$_("trail-search-retry")}</button>
        {:else if model.problem === "conflict" || model.problem === "missing"}
            <button type="button" disabled={model.busy} onclick={async () => { if (await model.load(true)) edit(undefined); }}>
                {$_("trail-send-reload")}
            </button>
        {/if}
    {/if}
    <fieldset disabled={model.busy}>
        {#if mode === "create" || mode === "rename"}
            <form onsubmit={event => { event.preventDefault(); submit(); }}>
                <label>{mode === "rename" ? $_("table-rename") : $_("table-save-as")}
                    <input bind:this={editor} bind:value={name} maxlength="100" required
                        class="border border-input-border rounded-lg" aria-invalid={duplicate} />
                </label>
                {#if duplicate}<p role="alert">{$_("table-view-invalid")}</p>{/if}
                <button type="submit" disabled={!name.trim() || duplicate}>{$_("save")}</button>
                <button type="button" onclick={() => edit(undefined)}>{$_("cancel")}</button>
            </form>
        {:else if mode}
            <p>{mode === "switch" ? $_("table-switch") : $_("table-delete")}</p>
            {#if mode === "switch"}
                <button type="button" onclick={() => switchView(true)}>{$_("save")}</button>
                <button type="button" onclick={() => switchView(false)}>{$_("table-discard")}</button>
            {:else}
                <button type="button" onclick={async () => { if (await model.remove()) edit(undefined); }}>{$_("delete")}</button>
            {/if}
            <button type="button" bind:this={cancelButton} onclick={() => edit(undefined)}>{$_("cancel")}</button>
        {:else if current}
            <div class="tools">
                <button type="button" disabled={!model.dirty} onclick={event => write(event.currentTarget, model.save())}>{$_("save")}</button>
                <button type="button" title={$_("table-rename")} aria-label={$_("table-rename")} onclick={() => edit("rename", current.name)}>
                    <i class="fa fa-pen" aria-hidden="true"></i>
                </button>
                <button type="button" title={$_("duplicate")} aria-label={$_("duplicate")} onclick={() => edit("create", copyName(current.name))}>
                    <i class="fa fa-copy" aria-hidden="true"></i>
                </button>
                <button type="button" title={$_("table-default")} aria-label={$_("table-default")} aria-pressed={current.is_default}
                    onclick={event => write(event.currentTarget, model.metadata(current.name, !current.is_default))}>
                    <i class="fa fa-star" aria-hidden="true"></i>
                </button>
                <button type="button" title={$_("delete")} aria-label={$_("delete")} onclick={() => edit("delete")}>
                    <i class="fa fa-trash" aria-hidden="true"></i>
                </button>
            </div>
        {/if}
        {#if !mode || mode === "switch"}
            <button type="button" onclick={() => edit("create")}><i class="fa fa-plus" aria-hidden="true"></i> {$_("table-save-as")}</button>
        {/if}
    </fieldset>
</section>

<style>
    .views { font-size: .8rem; padding: 0 .45rem .45rem; margin-bottom: .35rem; overflow-wrap: anywhere; }
    label { display: block; font-weight: 500; }
    select, input { display: block; width: 100%; padding: .45rem; margin: .25rem 0; font-weight: 400; }
    .tools { display: flex; flex-wrap: wrap; justify-content: space-between; }
    button { min-width: 2.25rem; min-height: 2.25rem; padding: .35rem; border-radius: .45rem; cursor: pointer; }
    button:enabled:hover, button[aria-pressed=true] { background: rgb(var(--secondary-hover)); }
    button[aria-pressed=false] { opacity: .5; }
    button:disabled { opacity: .4; cursor: default; }
    button:focus-visible { outline: 2px solid rgb(var(--input-border-focus)); }
    p { margin-block: .35rem; }
</style>
