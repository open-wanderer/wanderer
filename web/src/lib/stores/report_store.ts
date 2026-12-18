import type { ReportCategory, ReportKind } from "#lib/models/report.ts";

type Fetch = (url: RequestInfo | URL, config?: RequestInit) => Promise<Response>;

export interface ReportInput {
    kind: ReportKind;
    id: string;
    category: ReportCategory;
    comment: string;
    image?: File | null;
    forward?: boolean;
}

export type ReportErrorCode =
    | "duplicate"
    | "rate_limited"
    | "unavailable"
    | "own_content"
    | "image_type"
    | "image_size"
    | "comment_long"
    | "comment_required"
    | "generic";

/** The server refused a report; `code` says why, or is "generic" when it can't be told. */
export class ReportError extends Error {
    code: ReportErrorCode;

    constructor(code: ReportErrorCode) {
        super(code);
        this.name = "ReportError";
        this.code = code;
    }
}

const REPORT_CODES: Record<string, ReportErrorCode> = {
    report_duplicate: "duplicate",
    report_rate_limited: "rate_limited",
    target_unavailable: "unavailable",
    own_content: "own_content",
};

const ATTACHMENT_CODES: Record<string, ReportErrorCode> = {
    validation_invalid_mime_type: "image_type",
    validation_file_size_limit: "image_size",
};

const COMMENT_CODES: Record<string, ReportErrorCode> = {
    validation_max_text_constraint: "comment_long",
    validation_required: "comment_required",
};

// What the proxy answers when it refuses the comment itself.
const COMMENT_ISSUES: Record<string, ReportErrorCode> = {
    too_big: "comment_long",
    too_small: "comment_required",
    invalid_type: "comment_required",
};

function lookup(table: Record<string, ReportErrorCode>, code: unknown): ReportErrorCode | undefined {
    return typeof code === "string" && Object.hasOwn(table, code) ? table[code] : undefined;
}

function proxyIssue(detail: unknown): ReportErrorCode | undefined {
    if (!Array.isArray(detail)) return undefined;
    for (const issue of detail) {
        if (issue?.path?.[0] !== "comment") continue;
        const code = lookup(COMMENT_ISSUES, issue.code);
        if (code) return code;
    }
    return undefined;
}

async function refusal(response: Response): Promise<ReportErrorCode> {
    if (response.status === 413) return "image_size";
    if (response.status !== 400) return "generic";

    const body = await response.json().catch(() => null);
    return (
        lookup(REPORT_CODES, body?.data?.report?.code) ??
        lookup(ATTACHMENT_CODES, body?.data?.attachment?.code) ??
        lookup(COMMENT_CODES, body?.data?.comment?.code) ??
        proxyIssue(body?.detail) ??
        "generic"
    );
}

export async function reports_create(
    input: ReportInput,
    opts: { share?: string; signal?: AbortSignal } = {},
    f: Fetch = fetch,
): Promise<{ id: string }> {
    const form = new FormData();
    form.append("target_kind", input.kind);
    form.append("target_id", input.id);
    form.append("category", input.category);
    form.append("comment", input.comment);
    if (input.image) form.append("attachment", input.image, input.image.name);
    if (input.forward) form.append("forward", "true");

    const query = opts.share ? "?" + new URLSearchParams({ share: opts.share }) : "";
    let response: Response;
    try {
        response = await f("/api/v1/report/form" + query, {
            method: "PUT",
            body: form,
            signal: opts.signal,
        });
    } catch (cause) {
        if (opts.signal?.aborted || (cause instanceof Error && cause.name === "AbortError")) throw cause;
        throw new ReportError("generic");
    }

    if (!response.ok) throw new ReportError(await refusal(response));

    return await response.json();
}

/** The host a report on this record could also be sent to, or "" when it can't be forwarded or the server can't tell. */
export async function report_forward_host(kind: ReportKind, id: string, f: Fetch = fetch): Promise<string> {
    try {
        const response = await f("/api/v1/report/forward?" + new URLSearchParams({ kind, id }));
        if (!response.ok) return "";
        const body = await response.json();
        return typeof body?.host === "string" ? body.host : "";
    } catch {
        return "";
    }
}
