import type { Block } from "#lib/models/block.ts";
import { BlockLimitError, blocks_create } from "#lib/stores/block_store.ts";

/** Runs after a block was made, with the row the server returned. */
export type OnBlocked = (block: Block) => void | Promise<void>;

export interface BlockRequest {
    actorId: string;
    acct: string;
    onblocked?: OnBlocked;
    returnFocus?: HTMLElement | null;
}

export type BlockOutcome = { outcome: "blocked"; block: Block } | { outcome: "failed" | "limit" | "busy" };

class BlockDialogStore {
    target: BlockRequest | null = $state.raw(null);
    // Set while a request runs, so every surface can hold back its own actions on that user.
    pendingActorId: string | null = $state(null);
}

export const blockDialog = new BlockDialogStore();

/** Asks for the user's confirmation before blocking; the dialog is hosted once for all menus. */
export function confirmBlock(request: BlockRequest) {
    blockDialog.target = {
        ...request,
        returnFocus: request.returnFocus ?? (document.activeElement as HTMLElement | null),
    };
}

export function closeBlockDialog() {
    blockDialog.target = null;
}

/** Sends one block request at a time. A block that already exists counts as a success. */
export async function runBlock(actorId: string): Promise<BlockOutcome> {
    if (blockDialog.pendingActorId !== null) return { outcome: "busy" };

    blockDialog.pendingActorId = actorId;
    try {
        return { outcome: "blocked", block: await blocks_create(actorId) };
    } catch (error) {
        return { outcome: error instanceof BlockLimitError ? "limit" : "failed" };
    } finally {
        blockDialog.pendingActorId = null;
    }
}
