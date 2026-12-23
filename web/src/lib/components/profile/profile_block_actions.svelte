<script lang="ts">
    import { refreshAll } from "$app/navigation";
    import Button from "#lib/components/base/button.svelte";
    import Dropdown, { type DropdownItem } from "#lib/components/base/dropdown.svelte";
    import type { ViewerBlock } from "#lib/models/block.ts";
    import type { Follow } from "#lib/models/follow.ts";
    import type { Profile } from "#lib/models/profile.ts";
    import { blockDialog, confirmBlock } from "#lib/stores/block_dialog_store.svelte.ts";
    import { follows_create, follows_delete } from "#lib/stores/follow_store.ts";
    import { openReport } from "#lib/stores/report_dialog_store.svelte.ts";
    import { show_toast } from "#lib/stores/toast_store.svelte.ts";
    import { showBlockedNotice, unblockUser } from "#lib/util/block_util.ts";
    import { profileReportTarget } from "#lib/util/report_util.ts";
    import { tick } from "svelte";
    import { _ } from "svelte-i18n";

    interface Props {
        profile: Profile;
        follow: Follow | null;
        block: ViewerBlock | null;
        // Only whether someone is signed in matters here.
        user?: object | null;
        isOwnProfile: boolean;
        // False for the instance's own actor, which nobody reports.
        reportable: boolean;
    }

    let { profile, follow, block, user, isOwnProfile, reportable }: Props = $props();

    let busy = $state(false);
    let followLoading = $state(false);
    let triggerButton: HTMLButtonElement | undefined = $state();

    // A block that runs from here, or from the report dialog, holds back every other action on this user.
    const working = $derived(busy || blockDialog.pendingActorId === profile.id);

    const items: DropdownItem[] = $derived([
        ...(reportable && profileReportTarget(profile)
            ? [{ text: $_("report-profile"), value: "report", icon: "flag" }]
            : []),
        block
            ? { text: $_("unblock-user"), value: "unblock", icon: "unlock" }
            : { text: $_("block-user"), value: "block", icon: "ban" },
    ]);

    function showError(key: string) {
        show_toast({ type: "error", icon: "close", text: $_(key) });
    }

    async function focusTrigger() {
        await tick();
        triggerButton?.focus();
    }

    async function toggleFollow() {
        if (!user || working) return;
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

    async function unblock() {
        if (working || !block) return;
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

    // The page keeps the user's actions held back until it shows the block.
    async function showBlock() {
        busy = true;
        try {
            await showBlockedNotice();
        } finally {
            busy = false;
        }
    }

    function report() {
        const subject = profileReportTarget(profile);
        if (!subject) return;
        openReport({
            ...subject,
            authorBlocked: !!block,
            onblocked: showBlock,
            returnFocus: triggerButton,
        });
    }

    function handleMenu(item: DropdownItem) {
        if (item.value === "report") {
            report();
        } else if (item.value === "block") {
            confirmBlock({
                actorId: profile.id,
                acct: profile.acct,
                onblocked: showBlock,
                returnFocus: triggerButton,
            });
        } else if (item.value === "unblock") {
            unblock();
        }
    }
</script>

{#if !isOwnProfile && user}
    <div class="px-6 mt-4 flex items-center gap-2" aria-busy={working}>
        {#if !block}
            <Button
                loading={followLoading}
                disabled={working}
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
                    disabled={working}
                    bind:this={triggerButton}
                    onclick={toggleMenu}
                >
                    <i class="fa fa-ellipsis" aria-hidden="true"></i>
                </button>
            {/snippet}
        </Dropdown>
    </div>
{/if}
