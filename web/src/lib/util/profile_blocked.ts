import type { ViewerBlock } from "#lib/models/block.ts";
import { show_toast } from "#lib/stores/toast_store.svelte.ts";
import { unblockUser } from "#lib/util/block_util.ts";
import { getContext, setContext, tick } from "svelte";
import { _ } from "svelte-i18n";
import { get } from "svelte/store";

const KEY = Symbol("profile-reveal");

/** Lets a profile tab tell the profile layout that its blocked content is currently shown. */
export type SetProfileRevealed = (revealed: boolean) => void;

export function provideProfileReveal(setter: SetProfileRevealed) {
    setContext(KEY, setter);
}

export function useProfileReveal(): SetProfileRevealed {
    return getContext<SetProfileRevealed | undefined>(KEY) ?? (() => {});
}

/**
 * Unblocks from a blocked profile tab. A failure is reported here; success
 * moves focus to the profile name so the restored page is announced from its top.
 */
export async function unblockFromProfileTab(block: ViewerBlock, acct: string): Promise<void> {
    try {
        await unblockUser(block, acct);
    } catch {
        show_toast({
            type: "error",
            icon: "close",
            text: get(_)("error-unblocking-user"),
        });
        return;
    }
    await tick();
    document.getElementById("profile-name-heading")?.focus();
}
