<script lang="ts">
    import { REPORT_CATEGORIES, type ReportCategory } from "#lib/models/report.ts";
    import { _ } from "svelte-i18n";

    interface Props {
        value?: ReportCategory | "";
        error?: string;
        disabled?: boolean;
    }

    let { value = $bindable(""), error = "", disabled = false }: Props = $props();

    const uid = $props.id();
    const errorId = `${uid}-error`;

    let fieldset: HTMLFieldSetElement | undefined;

    export function focusFirst() {
        (
            fieldset?.querySelector<HTMLInputElement>("input:checked") ??
            fieldset?.querySelector<HTMLInputElement>("input")
        )?.focus();
    }
</script>

<fieldset
    bind:this={fieldset}
    class="min-w-0"
    {disabled}
    aria-describedby={error ? errorId : undefined}
>
    <legend class="text-base font-semibold mb-2">
        {$_("report-category-label")}<span aria-hidden="true"> *</span>
    </legend>
    <div
        class="border border-input-border rounded-lg divide-y divide-input-border overflow-hidden"
    >
        {#each REPORT_CATEGORIES as category}
            <label
                class="flex items-start gap-2 px-4 py-2 cursor-pointer has-focus-visible:ring-4 has-focus-visible:ring-inset ring-input-ring {value ===
                category
                    ? 'bg-input-background outline outline-1 -outline-offset-1 outline-input-border-focus'
                    : ''}"
            >
                <input
                    type="radio"
                    name="{uid}-category"
                    value={category}
                    bind:group={value}
                    class="mt-1.5 w-4 h-4 shrink-0 accent-primary dark:accent-white border-input-border"
                />
                <span class="min-w-0">
                    <span class="block text-base">{$_(`report-category-${category}`)}</span>
                    <span class="block text-sm text-gray-500 dark:text-gray-400">
                        {$_(`report-category-${category}-hint`)}
                    </span>
                </span>
            </label>
        {/each}
    </div>
    {#if error}
        <p
            id={errorId}
            class="mt-1 flex items-start gap-1 text-sm text-red-600 dark:text-red-400"
        >
            <i class="fa fa-circle-exclamation mt-1" aria-hidden="true"></i>
            <span>{error}</span>
        </p>
    {/if}
</fieldset>
