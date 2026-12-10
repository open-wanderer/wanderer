import type { ReportKind } from "#lib/models/report.ts";
import type { OnBlocked } from "#lib/stores/block_dialog_store.svelte.ts";

export interface ReportTarget {
    kind: ReportKind;
    id: string;
    title: string;
    acct: string;
    authorId: string;
    authorBlocked?: boolean;
    onblocked?: OnBlocked;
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
