import { refreshAll } from "$app/navigation";
import { MAX_BLOCKS, type Block, type ViewerBlock } from "#lib/models/block.ts";
import type { OnBlocked } from "#lib/stores/block_dialog_store.svelte.ts";
import { blocks_delete, blocks_for } from "#lib/stores/block_store.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { tick } from "svelte";
import { _ } from "svelte-i18n";
import { get } from "svelte/store";

const BLOCKED_TOAST_MS = 5000;
// The cap message is longer than the default toast.
const LIMIT_TOAST_MS = 6000;

/**
 * Removes a block and tells the user. A caller that updates its own view,
 * such as a list that drops the row, passes `refresh: false` to skip
 * reloading the page data.
 */
export async function unblockUser(block: Pick<Block, "id">, acct: string, opts: { refresh?: boolean } = {}): Promise<void> {
    await blocks_delete(block);

    show_toast({
        type: "success",
        icon: "check",
        text: get(_)("user-unblocked", { values: { acct } }),
    });

    if (opts.refresh ?? true) {
        await refreshAll();
    }
}

/**
 * Moves focus to the title of the trail or list that replaced the blocked
 * notice, because the button that was pressed is gone. Where the title is
 * hidden, as on the map page at phone width, the main region takes it.
 */
export async function focusUnblockedRecord(): Promise<void> {
    await tick();
    for (const selector of ["[data-record-title]", "main"]) {
        const target = document.querySelector<HTMLElement>(selector);
        target?.focus();
        if (target && document.activeElement === target) return;
    }
}

/** Refreshes the page data and moves focus to the heading of the notice that replaced the blocked content. */
export async function showBlockedNotice(): Promise<void> {
    await refreshAll();
    await tick();
    document.querySelector<HTMLElement>("[data-blocked-notice] h2")?.focus();
}

export function announceBlocked(acct: string): void {
    show_toast(
        { type: "success", icon: "check", text: get(_)("user-blocked", { values: { acct } }) },
        BLOCKED_TOAST_MS,
    );
}

export function showBlockError(outcome: "failed" | "limit"): void {
    if (outcome === "limit") {
        show_toast(
            { type: "error", icon: "close", text: get(_)("error-blocking-user-limit", { values: { limit: MAX_BLOCKS } }) },
            LIMIT_TOAST_MS,
        );
    } else {
        show_toast({ type: "error", icon: "close", text: get(_)("error-blocking-user") });
    }
}

/**
 * What follows a block: the surface's own step when it passed one, otherwise
 * a toast. A step that throws must not read as a failed block, because the
 * block exists.
 */
export async function finishBlock(block: Block, acct: string, onblocked?: OnBlocked): Promise<void> {
    if (!onblocked) {
        announceBlocked(acct);
        return;
    }
    try {
        await onblocked(block);
    } catch (error) {
        console.error(error);
    }
}

/**
 * Removes the viewer's block on an actor, also when it was made in another
 * tab. Returns false after showing the error toast when a request failed.
 */
export async function unblockAuthor(actorId: string, acct: string): Promise<boolean> {
    try {
        const block = await blocks_for(actorId);
        if (block) await unblockUser(block, acct);
        return true;
    } catch {
        show_toast({ type: "error", icon: "close", text: get(_)("error-unblocking-user") });
        return false;
    }
}

/**
 * Removes the block a record carries, so no lookup by author is needed.
 * Returns false after showing the error toast when the request failed, and
 * false without a request when the record has no block.
 */
export async function unblockViewerBlock(block: ViewerBlock | null | undefined, acct: string): Promise<boolean> {
    if (!block) return false;
    try {
        await unblockUser(block, acct);
        return true;
    } catch {
        show_toast({ type: "error", icon: "close", text: get(_)("error-unblocking-user") });
        return false;
    }
}
