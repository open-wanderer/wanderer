import type { Actor } from "./activitypub/actor";
import type { ViewerBlock } from "./block";

export class Comment {
    id?: string;
    text: string;
    author: string;
    trail: string;
    created?: string;
    updated?: string;
    iri?: string;
    // The viewer's block on this comment's author, set by the server.
    viewer_block?: ViewerBlock | null;
    expand?: {
        author: Actor
    }

    constructor(text: string, author: string, trail: string) {
        this.text = text;
        this.author = author;
        this.trail = trail;
    }
}