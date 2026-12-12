import { onDestroy, tick } from "svelte";
import type PhotoPicker from "./photo_picker.svelte";

export interface ModalPhotoSession {
    signal: AbortSignal;
    isCurrent: () => boolean;
    readonly failedFiles: readonly string[];
    notePrepared: (name: string) => void;
}

export function replacedPreparationFailure(name: string, failures: Iterable<string>): string | undefined {
    const names = [...failures];
    if (names.includes(name)) return name;
    const stem = (filename: string) => filename.replace(/\.[^.]+$/, "");
    const nameStem = stem(name);
    if (!nameStem) return;
    const matches = names.filter(failed => stem(failed) === nameStem);
    return matches.length === 1 ? matches[0] : undefined;
}

export function createModalPhotoSave(isOpen: () => boolean) {
    let lifetime: AbortController | undefined;
    let session = $state.raw<ModalPhotoSession>();
    let savingSession = $state.raw<ModalPhotoSession>();
    let failedFiles = $state.raw<string[]>([]);
    const submissions = new WeakMap<Event, ModalPhotoSession>();

    function close() {
        lifetime?.abort();
        lifetime = undefined;
        session = undefined;
        savingSession = undefined;
        failedFiles = [];
    }

    function open() {
        close();
        const controller = new AbortController();
        lifetime = controller;
        const isCurrent = () => !controller.signal.aborted && isOpen();
        session = {
            signal: controller.signal,
            isCurrent,
            get failedFiles() { return failedFiles; },
            notePrepared(name) {
                if (!isCurrent()) return;
                const replaced = replacedPreparationFailure(name, failedFiles);
                if (replaced !== undefined) failedFiles = failedFiles.filter(file => file !== replaced);
            },
        };
    }

    function onClose() {
        // Native close can be delivered after another session has opened.
        if (!isOpen()) close();
    }

    onDestroy(close);

    async function submit(
        event: SubmitEvent,
        picker: PhotoPicker | undefined,
        submitForm: (event: Event) => void | Promise<void>,
    ) {
        if (event.target !== event.currentTarget) return;
        // Felte's submit listener snapshots data immediately. Intercept both
        // the footer button and implicit submits, then let Felte validate and
        // submit the live form once all the preceding selections have settled.
        event.preventDefault();
        event.stopImmediatePropagation();
        const started = session;
        if (!started?.isCurrent() || savingSession === started || !picker) return;
        savingSession = started;
        failedFiles = [];
        try {
            const failed = await picker.beginSave();
            if (!started.isCurrent()) return;
            if (failed.length) {
                failedFiles = failed;
                return;
            }
            await tick();
            if (!started.isCurrent()) return;
            submissions.set(event, started);
            await submitForm(event);
        } finally {
            submissions.delete(event);
            if (savingSession === started) {
                picker.endSave();
                savingSession = undefined;
            }
        }
    }

    return {
        get session() { return session; },
        get saving() { return savingSession !== undefined; },
        open,
        close,
        onClose,
        submit,
        getSubmitGuard: (event?: Event) => event ? submissions.get(event)?.isCurrent : undefined,
    };
}
