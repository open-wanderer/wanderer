import type { SummitLog } from "#lib/models/summit_log.ts";

export function accountSummitLogCsv(logs: Pick<SummitLog, "date" | "text">[] = []): string {
    return logs.map(({ date, text }) => `${csvCell(date)},${csvCell(text)}\n`).join("");
}

function csvCell(value: string | undefined): string {
    const text = value ?? "";
    // Preserve the original text, except for the literal prefix on values
    // which a spreadsheet may interpret as formulas rather than content.
    const formula = /^[\s\p{Cc}\p{Cf}]*[=+\-@]/u.test(text.normalize("NFKC"));
    const literal = formula ? `'${text}` : text;
    return formula || /[",\r\n]/.test(literal) ? `"${literal.replaceAll('"', '""')}"` : literal;
}
