import { describe, expect, it } from "vitest";
import { listBlockOutcome } from "./list_block.ts";

const LIST_AUTHOR = "aaaaaaaaaaaaaaa";
const TRAIL_AUTHOR = "bbbbbbbbbbbbbbb";
const OTHER = "ccccccccccccccc";

function outcome(
    blockedId: string,
    options: { listPublic?: boolean; atOwnAddress?: boolean; trailAuthor?: string } = {},
) {
    return listBlockOutcome({
        blockedId,
        listAuthor: LIST_AUTHOR,
        listPublic: options.listPublic ?? true,
        atOwnAddress: options.atOwnAddress ?? false,
        trailAuthor: options.trailAuthor,
    });
}

describe("listBlockOutcome", () => {
    it("shows the notice in place for the author of a list open at its own address", () => {
        expect(outcome(LIST_AUTHOR, { atOwnAddress: true, listPublic: true })).toBe("notice");
        expect(outcome(LIST_AUTHOR, { atOwnAddress: true, listPublic: false })).toBe("notice");
    });

    it("moves a public list opened from the overview to its own address", () => {
        expect(outcome(LIST_AUTHOR, { listPublic: true })).toBe("open-address");
    });

    it("leaves a private list opened from the overview", () => {
        expect(outcome(LIST_AUTHOR, { listPublic: false })).toBe("leave-list");
    });

    it("leaves only the trail when its author is not the list's author", () => {
        expect(outcome(TRAIL_AUTHOR, { trailAuthor: TRAIL_AUTHOR })).toBe("leave-trail");
        expect(outcome(TRAIL_AUTHOR, { trailAuthor: TRAIL_AUTHOR, atOwnAddress: true })).toBe("leave-trail");
        expect(outcome(TRAIL_AUTHOR, { trailAuthor: TRAIL_AUTHOR, listPublic: false })).toBe("leave-trail");
    });

    it("lets the list's author win when the open trail is theirs too", () => {
        expect(outcome(LIST_AUTHOR, { trailAuthor: LIST_AUTHOR, atOwnAddress: true })).toBe("notice");
        expect(outcome(LIST_AUTHOR, { trailAuthor: LIST_AUTHOR })).toBe("open-address");
        expect(outcome(LIST_AUTHOR, { trailAuthor: LIST_AUTHOR, listPublic: false })).toBe("leave-list");
    });

    it("stays for anybody else", () => {
        expect(outcome(OTHER, { trailAuthor: TRAIL_AUTHOR })).toBe("stay");
        expect(outcome(OTHER)).toBe("stay");
        expect(outcome(OTHER, { atOwnAddress: true, listPublic: false })).toBe("stay");
    });

    it("does not match an author against a missing trail", () => {
        expect(outcome(TRAIL_AUTHOR)).toBe("stay");
    });
});
