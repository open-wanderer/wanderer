import type { Trail } from "#lib/models/trail.ts";
import type { Waypoint } from "#lib/models/waypoint.ts";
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
// mutable values while preserving File/Blob identity, opaque map handles,
// and prototypes for expanded GPX models.
export function copyTrailEditorValues<T>(value: T): T {
    if (value instanceof Blob) return value;
    if (value instanceof Date) return new Date(value) as T;
    if (Array.isArray(value)) return value.map(copyTrailEditorValues) as T;
    if (value !== null && typeof value === "object") {
        return Object.assign(
            Object.create(Object.getPrototypeOf(value)),
            Object.fromEntries(Object.entries(value).map(([key, field]) => [key, key === "marker" ? field : copyTrailEditorValues(field)])),
        );
    }
    return value;
}

const attachmentSlot = Symbol("trail editor attachment");

// Compare the submitted editor draft, not Felte's bookkeeping or the
// picker's separate File[]/preview state. Child attachments are part of
// their draft, and have to be compared by reference (not name or size).
export function snapshotTrailEditorFields({ expand, photos, thumbnail, _assetLinks, ...fields }: Partial<Trail>) {
    const attachments: Blob[] = [];
    function snapshot(value: unknown): unknown {
        if (value instanceof Blob) return [attachmentSlot, attachments.push(value) - 1];
        if (value instanceof Date) return new Date(value);
        if (Array.isArray(value)) return value.map(snapshot);
        if (value !== null && typeof value === "object") {
            return Object.fromEntries(Object.entries(value)
                .filter(([key, field]) => key !== "key" && key !== "marker" && field !== undefined)
                .sort(([left], [right]) => left < right ? -1 : left === right ? 0 : 1)
                .map(([key, field]) => [key, snapshot(field)]));
        }
        return value;
    }
    return {
        values: snapshot({
            ...fields,
            waypoints: expand?.waypoints_via_trail,
            logs: expand?.summit_logs_via_trail,
            tags: expand?.tags,
        }),
        attachments,
    };
}

export function sameTrailEditorFields(
    a: ReturnType<typeof snapshotTrailEditorFields>,
    b: ReturnType<typeof snapshotTrailEditorFields>,
) {
    return a.attachments.length === b.attachments.length &&
        a.attachments.every((attachment, index) => attachment === b.attachments[index]) &&
        deepEqual(a.values, b.values);
}

type WaypointDistance = Pick<Waypoint, "id" | "lat" | "lon" | "distance_from_start">;

function uniqueById<T>(items: readonly T[], idOf: (item: T) => string | undefined) {
    const matches = new Map<string, T | undefined>();
    for (const item of items) {
        const id = idOf(item);
        if (id) matches.set(id, matches.has(id) ? undefined : item);
    }
    return matches;
}

// Update only already-saved waypoint hints on the caller's private result
// copy. New, missing, ambiguous or concurrently moved points are not matched.
export function preserveExistingWaypointDistances(
    result: readonly WaypointDistance[] = [],
    live: readonly WaypointDistance[] = [],
    previouslySavedIds: readonly (string | undefined)[] = [],
) {
    if (!result.length || !live.length || !previouslySavedIds.length) return;
    const saved = uniqueById(previouslySavedIds, (id) => id);
    const current = uniqueById(live, (point) => point.id);
    for (const [id, point] of uniqueById(result, (point) => point.id)) {
        const draft = current.get(id);
        if (point && draft && saved.get(id) && point.lat === draft.lat && point.lon === draft.lon) {
            point.distance_from_start = draft.distance_from_start;
        }
    }
}
