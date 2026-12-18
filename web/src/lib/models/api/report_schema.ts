import { MAX_REPORT_COMMENT, REPORT_CATEGORIES, REPORT_KINDS } from "#lib/models/report.ts";
import { z } from "zod";

const ReportCreateSchema = z.object({
    target_kind: z.enum(REPORT_KINDS),
    target_id: z.string().length(15),
    category: z.enum(REPORT_CATEGORIES),
    comment: z.string()
        .transform((comment) => comment.replace(/\r\n/g, "\n").trim())
        .pipe(z.string().min(1).max(MAX_REPORT_COMMENT)),
    forward: z.literal("true").optional(),
})

export { ReportCreateSchema };
