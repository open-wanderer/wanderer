<script lang="ts">
    import { isHeic, prepareReportImage, type ReportImageError } from "#lib/util/report_image.ts";
    import { REPORT_IMAGE_TYPES } from "#lib/models/report.ts";
    import { onDestroy, tick } from "svelte";
    import { _ } from "svelte-i18n";

    interface Props {
        file?: File | null;
        converting?: boolean;
        error?: string;
        disabled?: boolean;
    }

    let {
        file = $bindable(null),
        converting = $bindable(false),
        error = "",
        disabled = false,
    }: Props = $props();

    const uid = $props.id();
    const hintId = `${uid}-hint`;
    const accept = [...REPORT_IMAGE_TYPES, "image/heic", "image/heif"].join(",");
    const rejectionKey: Record<ReportImageError, string> = {
        image_type: "report-error-image-type",
        image_size: "report-error-image-size",
    };

    let input: HTMLInputElement | undefined = $state();
    let addButton: HTMLButtonElement | undefined = $state();
    let removeButton: HTMLButtonElement | undefined = $state();
    let rejection: ReportImageError | "" = $state("");
    let previewUrl = $state("");
    let previewFailed = $state(false);
    // Each pick and each unmount takes a number; a conversion that finishes
    // under an older one has been replaced and must not set anything.
    let run = 0;

    $effect(() => {
        previewFailed = false;
        if (!file) {
            previewUrl = "";
            return;
        }
        const url = URL.createObjectURL(file);
        previewUrl = url;
        return () => URL.revokeObjectURL(url);
    });

    onDestroy(() => {
        run++;
    });

    /** Focuses "Remove image" while an image is selected, "Add image" otherwise. */
    export function focus() {
        (file ? removeButton : addButton)?.focus();
    }

    async function pick() {
        const chosen = input?.files?.[0];
        // Clearing the native input lets the same file be chosen again.
        if (input) input.value = "";
        if (!chosen) return;

        const mine = ++run;
        rejection = "";
        converting = isHeic(chosen);
        const result = await prepareReportImage(chosen);
        if (mine !== run) return;

        converting = false;
        if ("error" in result) {
            file = null;
            rejection = result.error;
            await tick();
            addButton?.focus();
        } else {
            file = result.file;
            await tick();
            removeButton?.focus();
        }
    }

    async function remove() {
        run++;
        file = null;
        rejection = "";
        if (input) input.value = "";
        await tick();
        addButton?.focus();
    }

    let message = $derived(rejection ? $_(rejectionKey[rejection]) : error);
</script>

{#snippet errorLine(text: string)}
    <p class="flex items-start gap-1 text-sm text-red-600 dark:text-red-400">
        <i class="fa fa-circle-exclamation mt-1" aria-hidden="true"></i>
        <span>{text}</span>
    </p>
{/snippet}

<div role="group" aria-label={$_("report-image-add")} aria-busy={converting} class="space-y-2">
    <input
        bind:this={input}
        type="file"
        {accept}
        class="hidden"
        tabindex="-1"
        aria-hidden="true"
        onchange={pick}
    />
    {#if file}
        <div class="flex flex-wrap items-center gap-2">
            <div class="flex min-w-0 flex-1 basis-48 items-center gap-2">
                {#if previewUrl && !previewFailed}
                    <img
                        src={previewUrl}
                        alt=""
                        class="w-16 aspect-square shrink-0 rounded-md border border-input-border object-cover"
                        onerror={() => (previewFailed = true)}
                    />
                {/if}
                <span class="min-w-0 flex-1 text-sm break-all line-clamp-2">{file.name}</span>
            </div>
            <button
                bind:this={removeButton}
                type="button"
                class="text-sm underline underline-offset-4 min-h-10 px-2 rounded-md focus-visible:ring-4 ring-input-ring focus-visible:outline-none"
                aria-label={$_("report-image-remove-label", { values: { name: file.name } })}
                aria-describedby={message ? hintId : undefined}
                {disabled}
                onclick={remove}
            >
                {$_("report-image-remove")}
            </button>
        </div>
        <div id={hintId} aria-live="polite">
            {#if message}{@render errorLine(message)}{/if}
        </div>
    {:else}
        <div>
            <button
                bind:this={addButton}
                type="button"
                class="btn-secondary min-h-10"
                aria-describedby={hintId}
                disabled={disabled || converting}
                onclick={() => input?.click()}
            >
                <i class="fa fa-image mr-1" aria-hidden="true"></i>
                {$_("report-image-add")}
            </button>
        </div>
        <div id={hintId} role="status">
            {#if converting}
                <p class="flex items-center gap-2 text-sm">
                    <span class="spinner spinner-small" aria-hidden="true"></span>
                    <span>{$_("report-image-converting")}</span>
                </p>
            {:else if message}
                {@render errorLine(message)}
            {:else}
                <p class="text-sm text-gray-500 dark:text-gray-400">{$_("report-image-hint")}</p>
            {/if}
        </div>
    {/if}
</div>
