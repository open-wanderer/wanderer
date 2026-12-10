import { refreshAll } from "$app/navigation";
import type { Block } from "#lib/models/block.ts";
import { blocks_delete } from "#lib/stores/block_store.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { tick } from "svelte";
import { _ } from "svelte-i18n";
import { get } from "svelte/store";

// The toast carries information (follows are not restored), so it stays
// longer than the default.
const UNBLOCK_TOAST_MS = 5000;

/**
 * Removes a block and tells the user. A caller that updates its own view,
 * such as a list that drops the row, passes `refresh: false` to skip
 * reloading the page data.
 */
export async function unblockUser(block: Block, acct: string, opts: { refresh?: boolean } = {}): Promise<void> {
    await blocks_delete(block);

    show_toast({
        type: "success",
        icon: "check",
        text: get(_)("user-unblocked", { values: { acct } }),
    }, UNBLOCK_TOAST_MS);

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
