import type { Trail } from "#lib/models/trail.ts";
import { deepEqual } from "#lib/util/deep_util.ts";

export function initialTrailFormValues(trail: Trail, defaults: { public: boolean; category: string }) {
    return {
        ...copyTrailEditorValues(trail),
        completed_at: completionDateValue(trail.completed_at),
        public: trail.id ? trail.public : defaults.public,
        category: trail.category || defaults.category,
        subcategory: trail.subcategory || "",
    };
}

export function completionDateValue(value?: string): string | undefined {
    return value?.substring(0, 10) || undefined;
}

// Felte can retain string arrays passed to setFields. Give the editor its own
// mutable values while preserving File/Blob identity and prototypes for
// expanded GPX models.
export function copyTrailEditorValues<T>(value: T): T {
    if (value instanceof Blob) return value;
    if (value instanceof Date) return new Date(value) as T;
    if (Array.isArray(value)) return value.map(copyTrailEditorValues) as T;
    if (value !== null && typeof value === "object") {
        return Object.assign(
            Object.create(Object.getPrototypeOf(value)),
            Object.fromEntries(Object.entries(value).map(([key, field]) => [key, copyTrailEditorValues(field)])),
        );
    }
    return value;
}

export type EditorSnapshot = {
    form: unknown;
    undo: number;
    redo: number;
    anchors: number;
};

type RouteState = {
    undoStack: readonly unknown[];
    redoStack: readonly unknown[];
    anchors: readonly unknown[];
};

/**
 * Captures what the user can edit while an async step is pending: the form
 * values and the route, whose edits all go through the undo history or the
 * anchor list. The location is left out: reverse geocodes write it on their
 * own, and a picked file looks its own location up afterwards.
 */
export function editorSnapshot(form: object, route: RouteState): EditorSnapshot {
    const { location: _location, ...values } = form as { location?: unknown };
    return {
        form: copyTrailEditorValues(values),
        undo: route.undoStack.length,
        redo: route.redoStack.length,
        anchors: route.anchors.length,
    };
}

export function editorUnchanged(before: EditorSnapshot, after: EditorSnapshot): boolean {
    return (
        before.undo === after.undo &&
        before.redo === after.redo &&
        before.anchors === after.anchors &&
        deepEqual(before.form, after.form)
    );
}

// The backend's generic upstream code says nothing the default text does not.
export function routeCalculationErrorText(error: unknown): string {
    if (error instanceof Error && error.message && error.message !== "valhalla_error") {
        return error.message;
    }
    return "Error calculating route";
}
