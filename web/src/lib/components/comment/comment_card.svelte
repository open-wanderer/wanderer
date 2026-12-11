<script lang="ts">
    import { sanitizeHTML } from "#lib/util/sanitize_html.ts";
    import type { Block } from "#lib/models/block.ts";
    import type { Comment } from "#lib/models/comment.ts";
    import { confirmBlock } from "#lib/stores/block_dialog_store.svelte.ts";
    import { openReport } from "#lib/stores/report_dialog_store.svelte.ts";
    import { currentUser } from "#lib/stores/user_store.ts";
    import { unblockAuthor } from "#lib/util/block_util.ts";
    import { formatTimeSince } from "#lib/util/format_util.ts";
    import { commentReportTarget } from "#lib/util/report_util.ts";
    import { _ } from "svelte-i18n";
    import { untrack } from "svelte";
    import { fade } from "svelte/transition";
    import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
    import Dropdown, { type DropdownItem } from "../base/dropdown.svelte";
    import Editor from "../base/editor.svelte";

    interface Props {
        comment: Comment;
        mode?: "show" | "edit";
        /** The actor the page revealed although the viewer blocked them. */
        blockedAuthor?: string;
        ondelete?: (comment: Comment) => void;
        onedit?: (data: { comment: Comment; text: string }) => void;
        /** Runs after the author of this comment was blocked from its menu; `opener` is the comment's id. */
        onblocked?: (block: Block, opener: string) => void;
        onunblock?: () => void | Promise<void>;
    }

    let {
        comment,
        mode = "show",
        blockedAuthor = undefined,
        ondelete,
        onedit,
        onblocked,
        onunblock,
    }: Props = $props();

    let editing: boolean = $state(false);
    let triggerButton: HTMLButtonElement | undefined = $state();

    let editedComment = $state(untrack(() => comment.text));

    $effect(() => {
        editedComment = comment.text;
    });

    let avatarSrc = $derived(
        comment.expand?.author.icon
            ? comment.expand?.author.icon
            : `https://api.dicebear.com/7.x/initials/svg?seed=${comment.expand?.author.preferred_username ?? ""}&backgroundType=gradientLinear`,
    );

    let timeSince = $derived(formatTimeSince(new Date(comment.created ?? "")));

    const subject = $derived(commentReportTarget(comment));
    const authorBlocked = $derived(!!blockedAuthor && blockedAuthor === subject?.authorId);
    const menuItems: DropdownItem[] = $derived(
        mode === "show" && $currentUser && subject && comment.author !== $currentUser.actor
            ? [
                  { text: $_("report-comment"), value: "report", icon: "flag" },
                  authorBlocked
                      ? { text: $_("unblock-user"), value: "unblock", icon: "unlock" }
                      : { text: $_("block-user"), value: "block", icon: "ban" },
              ]
            : [],
    );
    const afterBlock = $derived(
        onblocked && comment.id ? (block: Block) => onblocked(block, comment.id!) : undefined,
    );

    function deleteComment() {
        ondelete?.(comment);
    }

    function toggleEdit() {
        if (editing) {
            onedit?.({ comment: comment, text: editedComment });
        }
        editing = !editing;
    }

    function handleMenu(item: DropdownItem) {
        if (!subject) return;
        if (item.value === "report") {
            openReport({
                ...subject,
                authorBlocked,
                onblocked: afterBlock,
                returnFocus: triggerButton,
            });
        } else if (item.value === "block") {
            confirmBlock({
                actorId: subject.authorId,
                acct: subject.acct,
                onblocked: afterBlock,
                returnFocus: triggerButton,
            });
        } else if (item.value === "unblock") {
            if (onunblock) {
                onunblock();
            } else {
                unblockAuthor(subject.authorId, subject.acct);
            }
        }
    }
</script>

<div
    class="flex gap-4 items-start"
    data-comment-id={comment.id}
    in:fade={{ duration: 150 }}
    out:fade={{ duration: 150 }}
>
    <a
        href="/profile/{handleFromRecordWithIRI(comment)}"
        class="text-sm font-semibold shrink-0"
    >
        <img
            class="rounded-full w-10 aspect-square"
            src={avatarSrc}
            alt="avatar"
        />
    </a>
    <div class="min-w-0 flex-1">
        <div class="flex items-center">
            <p class="min-w-0 wrap-anywhere">
                <a
                    href="/profile/{handleFromRecordWithIRI(comment)}"
                    class="text-sm font-semibold"
                    >{handleFromRecordWithIRI(comment)}</a
                >
                <span class="text-xs text-gray-500 ml-2"
                    >{$_(`n-${timeSince.unit}-ago`, {
                        values: { n: timeSince.value },
                    })}
                    {comment.updated != comment.created
                        ? `(${$_("edited")})`
                        : ""}</span
                >
            </p>
            {#if mode == "edit"}
                <button
                    aria-label="Edit comment"
                    type="button"
                    class="btn-icon ml-2"
                    style="font-size: 0.75rem;"
                    onclick={toggleEdit}
                    ><i class="fa fa-{editing ? 'check' : 'pen'}"></i></button
                >
                <button
                    aria-label="Delete comment"
                    type="button"
                    class="btn-icon text-xs"
                    style="font-size: 0.75rem;"
                    onclick={() => {
                        if (editing) {
                            editing = false;
                        } else {
                            deleteComment();
                        }
                    }}><i class="fa {editing ? 'fa-close' : 'fa-trash'}"></i></button
                >
            {/if}
            {#if menuItems.length}
                <div class="ml-auto shrink-0 pl-2">
                    <Dropdown items={menuItems} onchange={handleMenu}>
                        {#snippet children({ toggleMenu: openDropdown, isOpen })}
                            <button
                                aria-label={$_("more-actions")}
                                aria-haspopup="menu"
                                aria-expanded={isOpen}
                                class="btn-icon flex items-center justify-center"
                                type="button"
                                bind:this={triggerButton}
                                onclick={openDropdown}
                            >
                                <i class="fa fa-ellipsis-vertical text-sm"></i>
                            </button>
                        {/snippet}
                    </Dropdown>
                </div>
            {/if}
        </div>
        {#if editing}
            <Editor extraClasses="mt-2" bind:value={editedComment}></Editor>
        {:else}
            {@html sanitizeHTML(comment.text)}
        {/if}
    </div>
</div>
