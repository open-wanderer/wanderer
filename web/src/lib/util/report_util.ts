import type { Comment } from "#lib/models/comment.ts";
import type { List } from "#lib/models/list.ts";
import type { Profile } from "#lib/models/profile.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import type { Trail } from "#lib/models/trail.ts";
import type { ReportTarget } from "#lib/stores/report_dialog_store.svelte.ts";
import { handleFromRecordWithIRI } from "#lib/util/activitypub_util.ts";
import { formatHTMLAsTextPreview } from "#lib/util/format_util.ts";
import { get } from "svelte/store";
import { _ } from "svelte-i18n";

/** What the report dialog needs to name a record; the menus add their own callbacks. */
export type ReportSubject = Pick<ReportTarget, "kind" | "id" | "title" | "acct" | "authorId">;

const EXCERPT_LENGTH = 120;

type Authored = {
    id?: string;
    author?: string;
    iri?: string;
    expand?: { author?: unknown };
};

/** The author's handle as the profile header prints it, with its leading "@", or null when the record carries no author to name. */
function authorOf(record: Authored): { acct: string; authorId: string } | null {
    const author = record.expand?.author as { id?: string } | undefined;
    if (!author) return null;
    try {
        return {
            acct: handleFromRecordWithIRI(record),
            authorId: author.id ?? record.author ?? "",
        };
    } catch {
        return null;
    }
}

function subject(kind: ReportSubject["kind"], record: Authored, title: string | undefined): ReportSubject | null {
    const author = authorOf(record);
    if (!author || !record.id) return null;
    return { kind, id: record.id, title: title || author.acct, ...author };
}

/**
 * `author` names the actor when the surface knows it better than the trail
 * does, such as a profile that lists the trails of another server.
 */
export function trailReportTarget(trail: Trail, author?: { id: string; acct: string }): ReportSubject | null {
    if (!author) return subject("trail", trail, trail.name?.trim());
    if (!trail.id) return null;
    return {
        kind: "trail",
        id: trail.id,
        title: trail.name?.trim() || author.acct,
        acct: author.acct,
        authorId: author.id,
    };
}

export function listReportTarget(list: List): ReportSubject | null {
    return subject("list", list, list.name?.trim());
}

export function summitLogReportTarget(log: SummitLog): ReportSubject | null {
    const time = new Date(log.date).getTime();
    const date = Number.isNaN(time)
        ? ""
        : new Date(time).toLocaleDateString(undefined, {
              month: "2-digit",
              day: "2-digit",
              year: "numeric",
              timeZone: "UTC",
          });
    return subject("summit_log", log, date ? get(_)("report-target-summit-log", { values: { date } }) : undefined);
}

export function commentReportTarget(comment: Comment): ReportSubject | null {
    const { text, truncated } = formatHTMLAsTextPreview(comment.text, EXCERPT_LENGTH);
    const excerpt = text.replace(/\s+/g, " ");
    return subject("comment", comment, excerpt ? (truncated ? `${excerpt}…` : excerpt) : undefined);
}

export function profileReportTarget(profile: Profile): ReportSubject | null {
    if (!profile.id || !profile.acct) return null;
    return {
        kind: "actor",
        id: profile.id,
        title: profile.username?.trim() || profile.acct,
        acct: profile.acct,
        authorId: profile.id,
    };
}
