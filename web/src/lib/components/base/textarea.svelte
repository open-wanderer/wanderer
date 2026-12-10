<script lang="ts">
    import { createBubbler } from 'svelte/legacy';

    const bubble = createBubbler();
    import { _ } from "svelte-i18n";

    interface Props {
        id?: string;
        name?: string;
        value?: string | number;
        placeholder?: string;
        rows?: number;
        label?: string;
        error?: string | string[] | null;
        extraClasses?: string;
        maxlength?: number;
        required?: boolean;
        disabled?: boolean;
        invalid?: boolean;
        describedby?: string;
    }

    let {
        id,
        name = "",
        value = $bindable(""),
        placeholder = "",
        rows = 3,
        label = "",
        error = "",
        extraClasses = "",
        maxlength,
        required = false,
        disabled = false,
        invalid = false,
        describedby,
    }: Props = $props();
</script>

<div>
    {#if label.length}
        <p class="text-sm font-medium mb-1">
            {label}
        </p>
    {/if}
    <textarea
        {id}
        {name}
        class="bg-input-background border border-input-border rounded-md p-3 resize-none transition-colors focus:border-input-border-focus focus:outline-none focus:ring-0 w-full {extraClasses}"
        {rows}
        {placeholder}
        {maxlength}
        {required}
        {disabled}
        aria-invalid={invalid ? "true" : undefined}
        aria-describedby={describedby}
        class:border-red-400={invalid || (error?.length ?? 0) > 0}
        class:bg-input-background-error={invalid || (error?.length ?? 0) > 0}
        bind:value
        onchange={bubble('change')}
></textarea>
    {#if error}
        <span class="textfield-error text-xs text-red-400">
            {error instanceof Array ? $_(error[0]) : error}
        </span>
    {/if}
</div>
