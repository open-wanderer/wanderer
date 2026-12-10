import type { ReportCategory, ReportKind } from "#lib/models/report.ts";

type Fetch = (url: RequestInfo | URL, config?: RequestInit) => Promise<Response>;

export interface ReportInput {
    kind: ReportKind;
    id: string;
    category: ReportCategory;
    comment: string;
}

/** The server refused a report; `code` is data.report.code or "generic". */
export class ReportError extends Error {
    code: string;

    constructor(code: string) {
        super(code);
        this.name = "ReportError";
        this.code = code;
    }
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

    const query = opts.share ? "?" + new URLSearchParams({ share: opts.share }) : "";
    const r = await f("/api/v1/report/form" + query, {
        method: "PUT",
        body: form,
        signal: opts.signal,
    });

    if (!r.ok) {
        const response = await r.json().catch(() => ({}));
        const code = response?.data?.report?.code;
        throw new ReportError(r.status === 400 && typeof code === "string" ? code : "generic");
    }

    return await r.json();
}
