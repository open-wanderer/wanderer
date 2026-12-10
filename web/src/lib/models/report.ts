export const REPORT_KINDS = ["trail", "list", "summit_log", "comment", "actor"] as const;
export const REPORT_CATEGORIES = ["spam", "illegal", "harassment", "sexual", "other"] as const;

export type ReportKind = (typeof REPORT_KINDS)[number];
export type ReportCategory = (typeof REPORT_CATEGORIES)[number];

// Mirrors the length the server enforces on a report's comment.
export const MAX_REPORT_COMMENT = 1000;

// Mirrors the limit and the types the server enforces on a report's image.
export const MAX_REPORT_IMAGE_BYTES = 10 * 1024 * 1024;
export const REPORT_IMAGE_TYPES = ["image/jpeg", "image/png", "image/webp"] as const;
