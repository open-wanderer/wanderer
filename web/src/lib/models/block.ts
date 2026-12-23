import type { Actor } from "./activitypub/actor";

// Mirrors the per-user cap the server enforces when a block is created.
export const MAX_BLOCKS = 2000

// The viewer's block on an author, as the server adds it to records of that author.
export type ViewerBlock = { id: string; created: string };

export class Block {
    id?: string;
    blocker: string;
    blocked: string;
    created?: string;
    expand?: {
        blocked?: Actor
    }

    constructor(blocker: string, blocked: string) {
        this.blocker = blocker;
        this.blocked = blocked;
    }
}
