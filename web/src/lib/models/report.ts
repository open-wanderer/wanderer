export const REPORT_KINDS = ["trail", "list", "summit_log", "comment", "actor"] as const;
export const REPORT_CATEGORIES = ["spam", "illegal", "harassment", "sexual", "other"] as const;

export type ReportKind = (typeof REPORT_KINDS)[number];
export type ReportCategory = (typeof REPORT_CATEGORIES)[number];

// Mirrors the length the server enforces on a report's comment.
export const MAX_REPORT_COMMENT = 1000;
