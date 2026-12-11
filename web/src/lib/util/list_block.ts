export type ListBlockOutcome = "notice" | "open-address" | "leave-list" | "leave-trail" | "stay";

/**
 * Decides what the lists page does after the viewer blocked somebody from the
 * menu of the open list or of a trail inside it.
 *
 * - notice: the list's author, and the list is open at its own address
 * - open-address: the list's author, a public list opened from the overview
 * - leave-list: the list's author, a private list opened from the overview
 * - leave-trail: the author of the open trail, who is not the list's author
 * - stay: anybody else
 */
export function listBlockOutcome({
    blockedId,
    listAuthor,
    listPublic,
    atOwnAddress,
    trailAuthor,
}: {
    blockedId: string;
    listAuthor: string;
    listPublic: boolean;
    atOwnAddress: boolean;
    trailAuthor?: string;
}): ListBlockOutcome {
    if (blockedId === listAuthor) {
        if (atOwnAddress) return "notice";
        return listPublic ? "open-address" : "leave-list";
    }
    if (trailAuthor !== undefined && blockedId === trailAuthor) return "leave-trail";
    return "stay";
}
