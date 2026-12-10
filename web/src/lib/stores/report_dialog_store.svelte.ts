import type { ReportKind } from "#lib/models/report.ts";

export interface ReportTarget {
    kind: ReportKind;
    id: string;
    title: string;
    acct: string;
    authorId: string;
    authorBlocked?: boolean;
    onblocked?: () => void | Promise<void>;
    returnFocus?: HTMLElement | null;
}

class ReportDialogStore {
    target: ReportTarget | null = $state.raw(null);
}

export const reportDialog = new ReportDialogStore();

export function openReport(target: ReportTarget) {
    reportDialog.target = {
        ...target,
        returnFocus: target.returnFocus ?? (document.activeElement as HTMLElement | null),
    };
}

export function closeReport() {
    reportDialog.target = null;
}
