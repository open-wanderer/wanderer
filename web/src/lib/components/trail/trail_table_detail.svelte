<script lang="ts">
    import { _ } from "svelte-i18n";

    let { label, values }: { label: string; values: string[] } = $props();
    const id = $props.id();
    let detail: HTMLDivElement;

    function closeOnFocusLeave(event: FocusEvent) {
        const next = event.relatedTarget;
        if (next instanceof Node && !detail.contains(next) && detail.matches(":popover-open")) {
            detail.hidePopover();
        }
    }
</script>

<button type="button" class="summary" popovertarget={id} title={values.join(", ")} onfocusout={closeOnFocusLeave}
    aria-label={`${label}: ${values.join(", ")}`}>
    <span class="truncate">{values.slice(0, 2).join(", ")}</span>
    {#if values.length > 2}<span class="shrink-0">+{values.length - 2}</span>{/if}
</button>
<div popover="auto" {id} bind:this={detail} onfocusout={closeOnFocusLeave}
    class="detail bg-menu-background text-content border border-input-border rounded-xl shadow-lg">
    <div class="flex items-center justify-between gap-4 mb-2 font-medium">
        {label}
        <button type="button" class="btn-icon" aria-label={$_("close")} popovertarget={id} popovertargetaction="hide">
            <i class="fa fa-xmark" aria-hidden="true"></i>
        </button>
    </div>
    {#each values as value}<div>{value}</div>{/each}
</div>

<style>
    .summary { display: flex; width: 100%; gap: .4rem; cursor: pointer; }
    .summary:hover { text-decoration: underline; }
    .detail { position: fixed; inset: 0; margin: auto; width: min(22rem, 100vw - 2rem); height: fit-content;
        max-height: 75dvh; overflow: auto; padding: 1rem; white-space: normal; overflow-wrap: anywhere; }
</style>
