<script lang="ts">
    import { refreshAll } from "$app/navigation";
    import Button from "#lib/components/base/button.svelte";
    import Dropdown, { type DropdownItem } from "#lib/components/base/dropdown.svelte";
    import ConfirmModal from "#lib/components/confirm_modal.svelte";
    import { MAX_BLOCKS, type Block } from "#lib/models/block.ts";
    import type { Follow } from "#lib/models/follow.ts";
    import type { Profile } from "#lib/models/profile.ts";
    import { BlockLimitError, blocks_create } from "#lib/stores/block_store.ts";
    import { follows_create, follows_delete } from "#lib/stores/follow_store.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { unblockUser } from "#lib/util/block_util.ts";
    import { tick } from "svelte";
    import { _ } from "svelte-i18n";

    interface Props {
        profile: Profile;
        follow: Follow | null;
        block: Block | null;
        // Only whether someone is signed in matters here.
        user?: object | null;
        isOwnProfile: boolean;
    }

    let { profile, follow, block, user, isOwnProfile }: Props = $props();

    // The cap message is longer than the default toast.
    const LIMIT_TOAST_MS = 6000;

    let busy = $state(false);
    let followLoading = $state(false);
    let triggerButton: HTMLButtonElement | undefined = $state();
    let confirmModal: ConfirmModal | undefined = $state();

    const items: DropdownItem[] = $derived(
        block
            ? [{ text: $_("unblock-user"), value: "unblock", icon: "unlock" }]
            : [{ text: $_("block-user"), value: "block", icon: "ban" }],
    );

    function showError(key: string, ...duration: [number?]) {
        show_toast({ type: "error", icon: "close", text: $_(key, { values: { limit: MAX_BLOCKS } }) }, ...duration);
    }

    async function focusTrigger() {
        await tick();
        triggerButton?.focus();
    }

    async function toggleFollow() {
        if (!user || busy) return;
        busy = followLoading = true;
        try {
            if (follow) {
                await follows_delete(follow);
            } else {
                await follows_create(profile.id);
            }
            await refreshAll();
        } catch {
            showError("error-updating-follow");
        } finally {
            busy = followLoading = false;
        }
    }

    async function blockUser() {
        if (busy) return;
        busy = true;
        try {
            try {
                await blocks_create(profile.id);
            } catch (e) {
                if (e instanceof BlockLimitError) {
                    showError("error-blocking-user-limit", LIMIT_TOAST_MS);
                } else {
                    showError("error-blocking-user");
                }
                busy = false;
                await focusTrigger();
                return;
            }
            await refreshAll();
            await tick();
            document.querySelector<HTMLElement>("[data-blocked-notice] h2")?.focus();
        } finally {
            busy = false;
        }
    }

    async function unblock() {
        if (busy || !block) return;
        busy = true;
        try {
            try {
                await unblockUser(block, profile.acct);
            } catch {
                showError("error-unblocking-user");
                busy = false;
                await focusTrigger();
                return;
            }
            await tick();
            document.getElementById("profile-name-heading")?.focus();
        } finally {
            busy = false;
        }
    }

    function handleMenu(item: DropdownItem) {
        if (item.value === "block") {
            confirmModal?.openModal();
        } else if (item.value === "unblock") {
            unblock();
        }
    }
</script>

{#if !isOwnProfile && user}
    <div class="px-6 mt-4 flex items-center gap-2" aria-busy={busy}>
        {#if !block}
            <Button
                loading={followLoading}
                disabled={busy}
                primary={!follow}
                secondary={!!follow}
                icon={follow ? "check" : ""}
                onclick={toggleFollow}
            >
                {#if follow}
                    {follow.status == "accepted"
                        ? $_("following")
                        : $_("follow-request-pending")}
                {:else}
                    {$_("follow")}
                {/if}
            </Button>
        {/if}
        <Dropdown {items} onchange={handleMenu}>
            {#snippet children({ toggleMenu, isOpen })}
                <button
                    type="button"
                    class="btn-icon h-10 flex items-center justify-center"
                    aria-label={$_("more-actions")}
                    aria-haspopup="menu"
                    aria-expanded={isOpen}
                    disabled={busy}
                    bind:this={triggerButton}
                    onclick={toggleMenu}
                >
                    <i class="fa fa-ellipsis" aria-hidden="true"></i>
                </button>
            {/snippet}
        </Dropdown>
    </div>
    <ConfirmModal
        bind:this={confirmModal}
        title={$_("block-confirm-title", { values: { acct: profile.acct } })}
        text={$_("block-confirm-lead", { values: { acct: profile.acct } })}
        action="block-user"
        deny="block-cancel"
        initialFocus="deny"
        danger
        onconfirm={blockUser}
        oncancel={focusTrigger}
    >
        <div class="max-h-[50dvh] overflow-y-auto space-y-4">
            <p class="wrap-anywhere">
                {$_("block-confirm-lead", { values: { acct: profile.acct } })}
            </p>
            <ul class="list-disc pl-6 space-y-2">
                <li>{$_("block-effect-hidden")}</li>
                <li>{$_("block-effect-follows")}</li>
                <li>{$_("block-effect-shares")}</li>
                <li>{$_("block-effect-private")}</li>
            </ul>
        </div>
    </ConfirmModal>
{/if}
