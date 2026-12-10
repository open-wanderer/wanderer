<script lang="ts">
    import type { InstanceSettings } from "#lib/models/instance_settings.ts";
    import {
        ANNOUNCEMENT_COOKIE,
        announcementId,
        instanceText,
    } from "#lib/util/instance_util.ts";
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import { marked } from "marked";
    import { untrack } from "svelte";
    import { _, locale } from "svelte-i18n";
    import { slide } from "svelte/transition";

    interface Props {
        instance: InstanceSettings | undefined;
        // The id the visitor's cookie held when the page was rendered.
        dismissed: string | undefined;
    }

    let { instance, dismissed }: Props = $props();

    const id = $derived(announcementId(instance));
    const text = $derived(instanceText(instance, "announcement", $locale));
    let dismissedId = $state(untrack(() => dismissed));

    function dismiss() {
        dismissedId = id;
        document.cookie = `${ANNOUNCEMENT_COOKIE}=${id}; path=/; max-age=31536000; samesite=lax`;
    }
</script>

{#if text && dismissedId !== id}
    <aside
        class="instance-hint flex items-center gap-4 bg-menu-background border-b border-separator px-4 py-3 text-sm"
        aria-label={$_("announcement")}
        out:slide
    >
        <p class="announcement grow text-center wrap-anywhere">
            {@html sanitizeHTML(
                marked.parseInline(text, { async: false, breaks: true }),
            )}
        </p>
        <button
            type="button"
            aria-label={$_("dismiss")}
            class="btn-icon shrink-0"
            onclick={dismiss}><i class="fa fa-close"></i></button
        >
    </aside>
{/if}

<style>
    .announcement :global(a) {
        font-weight: 500;
        text-decoration: underline;
        text-underline-offset: 0.2em;
    }
</style>
