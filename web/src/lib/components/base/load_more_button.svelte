<script lang="ts">
    import { _ } from "svelte-i18n";

    interface Props {
        loading?: boolean;
        /** The last page failed: shows `error` and offers to try again. */
        failed?: boolean;
        disabled?: boolean;
        loadingLabel: string;
        error?: string;
        onclick: () => void;
    }

    let { loading = false, failed = false, disabled = false, loadingLabel, error, onclick }: Props = $props();
</script>

<div class="load-more-control">
    {#if failed && error}<p role="alert">{error}</p>{/if}
    <button type="button" class="load-more-button" disabled={loading || disabled} aria-busy={loading} {onclick}>
        {#if loading}<i class="fa fa-spinner fa-spin" aria-hidden="true"></i>{/if}
        {loading ? loadingLabel : $_(failed ? "trail-search-retry" : "trail-results-load-more")}
    </button>
</div>

<style>
    .load-more-control { align-items: center; display: flex; flex-direction: column; gap: .5rem; }
    .load-more-button { border: 1px solid rgba(var(--input-border)); border-radius: .5rem; cursor: pointer; display: inline-flex; font-size: .9rem; gap: .6rem; justify-content: center; min-width: 10rem; padding: .7rem 1.3rem; }
    .load-more-button:hover { background: rgba(var(--input-background)); }
    .load-more-button:disabled { cursor: wait; opacity: .6; }
</style>
