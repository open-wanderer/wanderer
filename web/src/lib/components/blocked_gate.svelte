<script lang="ts">
    import Button from "#lib/components/base/button.svelte";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { tick, type Snippet } from "svelte";
    import { _ } from "svelte-i18n";

    interface Props {
        blocked: boolean;
        acct: string;
        kind: "profile" | "trail" | "list";
        onunblock: () => Promise<void>;
        onreveal?: () => Promise<void>;
        onhide?: () => void;
        children: Snippet;
    }

    let { blocked, acct, kind, onunblock, onreveal, onhide, children }: Props = $props();

    const uid = $props.id();
    const noticeBodyKeys = {
        profile: "blocked-notice-profile",
        trail: "blocked-notice-trail",
        list: "blocked-notice-list",
    } as const;

    // Component-local on purpose: a reveal must not survive a reload or navigation.
    let revealed = $state(false);
    let revealing = $state(false);
    let unblocking = $state(false);

    let noticeTitle: HTMLHeadingElement | undefined = $state();
    let revealBarFirstControl: HTMLButtonElement | undefined = $state();

    // An unblock followed by a new block must start from the notice again.
    $effect(() => {
        if (!blocked) revealed = false;
    });

    async function reveal() {
        if (revealing) return;
        if (onreveal) {
            revealing = true;
            try {
                await onreveal();
            } catch {
                show_toast({
                    type: "error",
                    icon: "close",
                    text: $_("error-showing-blocked-content"),
                });
                return;
            } finally {
                revealing = false;
            }
        }
        revealed = true;
        await tick();
        revealBarFirstControl?.focus();
    }

    async function hide() {
        onhide?.();
        revealed = false;
        await tick();
        noticeTitle?.focus();
    }

    async function unblock() {
        if (unblocking) return;
        unblocking = true;
        try {
            await onunblock();
        } catch {
            // onunblock reports its own failure; the gate only has to become usable again.
        } finally {
            unblocking = false;
        }
    }

    const textButtonClasses =
        "text-sm underline underline-offset-4 min-h-10 px-2 rounded-md focus-visible:ring-4 ring-input-ring disabled:opacity-50";
</script>

{#if !blocked}
    {@render children()}
{:else if revealed}
    <div
        class="border border-input-border bg-input-background rounded-lg p-4 text-sm flex flex-wrap items-center justify-between gap-4 mb-4"
    >
        <p>{$_("blocked-reveal-bar")}</p>
        <div class="flex gap-4">
            <button
                type="button"
                class={textButtonClasses}
                bind:this={revealBarFirstControl}
                onclick={hide}
            >
                {$_("hide-content-again")}
            </button>
            <button
                type="button"
                class={textButtonClasses}
                disabled={unblocking}
                aria-busy={unblocking}
                onclick={unblock}
            >
                {$_("unblock-user")}
            </button>
        </div>
    </div>
    {@render children()}
{:else}
    <section
        class="border border-input-border bg-input-background dark:bg-background rounded-xl p-8 max-w-xl mx-auto text-center"
        aria-labelledby="{uid}-title"
        data-blocked-notice
    >
        <i class="fa fa-ban text-2xl text-gray-500 dark:text-gray-400" aria-hidden="true"></i>
        <h2
            id="{uid}-title"
            class="mt-6 text-xl font-semibold leading-tight text-balance"
            tabindex="-1"
            bind:this={noticeTitle}
        >
            {$_("blocked-notice-title")}
        </h2>
        <p class="mt-2 text-base text-gray-500 dark:text-gray-400">
            {$_(noticeBodyKeys[kind])}
        </p>
        <p class="mt-1 text-sm text-gray-500 dark:text-gray-400 break-all">{acct}</p>
        <div class="mt-6 flex flex-wrap justify-center items-center gap-4">
            <Button primary loading={unblocking} extraClasses="min-h-10" onclick={unblock}>
                {$_("unblock-user")}
            </Button>
            <button
                type="button"
                class="{textButtonClasses} flex items-center gap-2"
                disabled={revealing}
                aria-busy={revealing}
                onclick={reveal}
            >
                {$_("show-anyway")}
                {#if revealing}
                    <span class="spinner spinner-small" aria-hidden="true"></span>
                {/if}
            </button>
        </div>
    </section>
{/if}
