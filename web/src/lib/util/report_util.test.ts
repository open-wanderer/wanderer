import { addMessages, init } from "svelte-i18n";
import { beforeAll, describe, expect, it } from "vitest";
import messages from "#lib/i18n/locales/en.json";
import type { Comment } from "#lib/models/comment.ts";
import type { List } from "#lib/models/list.ts";
import type { Profile } from "#lib/models/profile.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import type { Trail } from "#lib/models/trail.ts";
import {
    commentReportTarget,
    listReportTarget,
    profileReportTarget,
    summitLogReportTarget,
    trailReportTarget,
} from "./report_util.ts";

beforeAll(() => {
    addMessages("en", messages);
    init({ fallbackLocale: "en", initialLocale: "en" });
});

const local = { id: "aaaaaaaaaaaaaaa", preferred_username: "bob" };
const remote = { id: "rrrrrrrrrrrrrrr", preferred_username: "eve" };

function record<T>(fields: Record<string, unknown>, author: object | null = local): T {
    return { id: "xxxxxxxxxxxxxxx", author: (author as { id?: string })?.id, expand: author ? { author } : {}, ...fields } as T;
}

describe("trailReportTarget and listReportTarget", () => {
    it("names a local record by its name and its author's handle with the leading @", () => {
        const iri = "https://wanderer.test/api/v1/trail/xxxxxxxxxxxxxxx";

        expect(trailReportTarget(record<Trail>({ name: "Ridge walk", iri }))).toEqual({
            kind: "trail",
            id: "xxxxxxxxxxxxxxx",
            title: "Ridge walk",
            acct: "@bob@wanderer.test",
            authorId: local.id,
        });
        expect(listReportTarget(record<List>({ name: "Favourites", iri }))).toMatchObject({
            kind: "list",
            title: "Favourites",
            acct: "@bob@wanderer.test",
        });
    });

    it("uses the host of a remote record", () => {
        const target = trailReportTarget(
            record<Trail>({ name: "Far away", iri: "https://remote.example/api/v1/trail/x" }, remote),
        );

        expect(target).toMatchObject({ acct: "@eve@remote.example", authorId: remote.id });
    });

    it("gives the plain username when the record has no address", () => {
        expect(trailReportTarget(record<Trail>({ name: "Old" }))?.acct).toBe("@bob");
    });

    it("falls back to the handle when the name is empty", () => {
        expect(trailReportTarget(record<Trail>({ name: "   ", iri: "https://a.test/x" }))?.title).toBe("@bob@a.test");
    });

    it("takes the author id from the relation when the expanded actor has none", () => {
        const target = trailReportTarget(
            record<Trail>({ name: "T", author: "fallbackfallbac", iri: "https://a.test/x" }, { preferred_username: "bob" }),
        );

        expect(target?.authorId).toBe("fallbackfallbac");
    });

    it("gives null for a record without an expanded author", () => {
        expect(trailReportTarget(record<Trail>({ name: "T" }, null))).toBeNull();
        expect(listReportTarget(record<List>({ name: "L" }, null))).toBeNull();
    });

    it("gives null instead of throwing for an address that is not a URL", () => {
        expect(trailReportTarget(record<Trail>({ name: "T", iri: "not a url" }))).toBeNull();
    });

    it("takes the author from the surface when it names one, whatever the record carries", () => {
        const author = { id: "localactor00001", acct: "@eve@remote.example" };

        expect(
            trailReportTarget(record<Trail>({ name: "Far away", iri: "https://local.test/api/v1/trail/x" }), author),
        ).toEqual({ kind: "trail", id: "xxxxxxxxxxxxxxx", title: "Far away", acct: author.acct, authorId: author.id });
        expect(trailReportTarget(record<Trail>({ name: "T" }, null), author)).toMatchObject({
            acct: author.acct,
            authorId: author.id,
        });
        expect(trailReportTarget(record<Trail>({ name: " " }, null), author)?.title).toBe(author.acct);
        expect(trailReportTarget(record<Trail>({ id: undefined }, null), author)).toBeNull();
    });
});

describe("summitLogReportTarget", () => {
    it("names the log by its date in UTC", () => {
        const date = "2026-03-01T23:30:00Z";
        const target = summitLogReportTarget(record<SummitLog>({ date, iri: "https://a.test/x" }));
        const expected = new Date(date).toLocaleDateString(undefined, {
            month: "2-digit",
            day: "2-digit",
            year: "numeric",
            timeZone: "UTC",
        });

        expect(target).toMatchObject({ kind: "summit_log", title: `Summit log on ${expected}`, acct: "@bob@a.test" });
        expect(target?.title).toContain("2026");
    });

    it("falls back to the handle without a usable date", () => {
        expect(summitLogReportTarget(record<SummitLog>({ date: "", iri: "https://a.test/x" }))?.title).toBe("@bob@a.test");
        expect(summitLogReportTarget(record<SummitLog>({ date: "nonsense", iri: "https://a.test/x" }))?.title).toBe(
            "@bob@a.test",
        );
    });

    it("gives null without an expanded author", () => {
        expect(summitLogReportTarget(record<SummitLog>({ date: "2026-03-01" }, null))).toBeNull();
    });
});

describe("commentReportTarget", () => {
    it("shows the text without markup", () => {
        const target = commentReportTarget(
            record<Comment>({ text: "<p>Hello <strong>world</strong></p><script>alert(1)</script>", iri: "https://a.test/c" }),
        );

        expect(target).toMatchObject({ kind: "comment", title: "Hello world", acct: "@bob@a.test" });
    });

    it("cuts at 120 characters with an ellipsis only when it cut", () => {
        const cut = commentReportTarget(record<Comment>({ text: "a".repeat(121), iri: "https://a.test/c" }));
        const exact = commentReportTarget(record<Comment>({ text: "b".repeat(120), iri: "https://a.test/c" }));

        expect(cut?.title).toBe("a".repeat(120) + "…");
        expect(exact?.title).toBe("b".repeat(120));
    });

    it("joins lines into one", () => {
        const target = commentReportTarget(record<Comment>({ text: "<p>one</p><p>two\n  three</p>", iri: "https://a.test/c" }));

        expect(target?.title).toBe("one two three");
    });

    it("falls back to the handle when there is no text", () => {
        expect(commentReportTarget(record<Comment>({ text: "", iri: "https://a.test/c" }))?.title).toBe("@bob@a.test");
        expect(commentReportTarget(record<Comment>({ text: "<p></p>", iri: "https://a.test/c" }))?.title).toBe("@bob@a.test");
    });

    it("gives null without an expanded author", () => {
        expect(commentReportTarget(record<Comment>({ text: "x" }, null))).toBeNull();
    });
});

describe("profileReportTarget", () => {
    const profile = (fields: Partial<Profile> = {}) =>
        ({ id: "pppppppppppppp1", username: "Bob the Hiker", acct: "@bob@a.test", preferredUsername: "bob", ...fields }) as Profile;

    it("names the profile by its display name and shows the handle as printed on the profile", () => {
        expect(profileReportTarget(profile())).toEqual({
            kind: "actor",
            id: "pppppppppppppp1",
            title: "Bob the Hiker",
            acct: "@bob@a.test",
            authorId: "pppppppppppppp1",
        });
    });

    it("falls back to the handle without a display name", () => {
        expect(profileReportTarget(profile({ username: "  " }))?.title).toBe("@bob@a.test");
        expect(profileReportTarget(profile({ username: undefined as unknown as string }))?.title).toBe("@bob@a.test");
    });

    it("gives null for a profile that cannot be named", () => {
        expect(profileReportTarget(profile({ acct: "" }))).toBeNull();
        expect(profileReportTarget(profile({ id: "" }))).toBeNull();
    });
});
