import type { TrailFilter } from "./trail";

type ColumnDefinition = {
    label: string; width: number; min: number; max: number; visible: boolean;
} & ({ sortable: true; id: TrailFilter["sort"] } | { sortable: false; id: string });

export const trailColumns = [
    { id: "name", label: "name", width: 280, min: 128, max: 640, visible: true, sortable: true },
    { id: "distance", label: "distance", width: 128, min: 96, max: 400, visible: true, sortable: true },
    { id: "duration", label: "duration", width: 128, min: 96, max: 400, visible: true, sortable: true },
    { id: "difficulty", label: "difficulty", width: 168, min: 96, max: 400, visible: true, sortable: true },
    { id: "elevation_gain", label: "elevation-gain", width: 112, min: 80, max: 400, visible: true, sortable: true },
    { id: "like_count", label: "likes", width: 100, min: 72, max: 400, visible: true, sortable: true },
    { id: "created", label: "creation-date", width: 160, min: 112, max: 400, visible: true, sortable: true },
    { id: "date", label: "date", width: 140, min: 112, max: 400, visible: true, sortable: true },
    { id: "elevation_loss", label: "elevation-loss", width: 112, min: 80, max: 400, visible: false, sortable: true },
    { id: "category", label: "category", width: 180, min: 100, max: 400, visible: false, sortable: false },
    { id: "subcategory", label: "subcategory", width: 180, min: 100, max: 400, visible: false, sortable: false },
    { id: "location", label: "location", width: 220, min: 110, max: 560, visible: false, sortable: false },
    { id: "author", label: "author", width: 224, min: 110, max: 480, visible: false, sortable: false },
    { id: "tags", label: "tags", width: 210, min: 108, max: 480, visible: false, sortable: false },
    { id: "completed", label: "completed", width: 168, min: 88, max: 400, visible: false, sortable: false },
    { id: "visibility", label: "visibilty", width: 128, min: 80, max: 400, visible: false, sortable: false },
    { id: "moving_duration", label: "table-moving-time", width: 166, min: 108, max: 400, visible: false, sortable: false },
    { id: "elapsed_duration", label: "table-elapsed-time", width: 146, min: 108, max: 400, visible: false, sortable: false },
] as const satisfies readonly ColumnDefinition[];

export const defaultColumns = trailColumns.filter(column => column.visible);

export type TrailColumn = typeof trailColumns[number];
export type ColumnId = TrailColumn["id"];
export type ColumnWidths = Partial<Record<ColumnId, number>>;
export type TableLayout = { id: ColumnId; visible: boolean; width?: number }[];
export const selectionWidth = 48;

export function timeHint(id: ColumnId) {
    if (id === "duration") return "table-duration-hint";
    if (id === "moving_duration") return "table-moving-hint";
    if (id === "elapsed_duration") return "table-elapsed-hint";
}

export function defaultLayout(): TableLayout {
    return trailColumns.map(({ id, visible }) => ({ id, visible }));
}

export function visibleColumns(layout: TableLayout) {
    return layout.filter(item => item.visible).map(item => trailColumns.find(column => column.id === item.id)!);
}

export function clampWidth(column: TrailColumn, width: number) {
    return Math.max(column.min, Math.min(column.max, Math.round(width)));
}

// Cap the preferred name while scrolling. When everything fits, the name
// can safely fill the remaining space without changing the saved preference.
export function renderedWidths(widths: ColumnWidths, available: number, columns: readonly TrailColumn[] = defaultColumns) {
    const result = columns.map(column => widths[column.id] ?? column.width);
    if (available > 0) {
        const remaining = available - result.slice(1).reduce((sum, width) => sum + width, selectionWidth);
        result[0] = Math.max(remaining, Math.min(result[0], Math.floor(available * 0.45)));
    }
    return result;
}

export function layoutKey(userId?: string) {
    return `trailTableLayout:${userId ? `user:${userId}` : "guest"}`;
}

export function normalizeLayout(value: unknown): TableLayout {
    if (!value || typeof value !== "object" || !("version" in value) || value.version !== 1 ||
        !("columns" in value) || !Array.isArray(value.columns)) return defaultLayout();

    const remaining = new Set<ColumnId>(trailColumns.map(column => column.id));
    const result: TableLayout = [];
    for (const item of value.columns) {
        const column = trailColumns.find(column => column.id === item?.id);
        if (!column || !remaining.delete(column.id)) continue;
        const entry = {
            id: column.id,
            visible: column.id === "name" || (typeof item.visible === "boolean" ? item.visible : column.visible),
            width: Number.isFinite(item.width) && item.width > 0 ? clampWidth(column, item.width) : undefined,
        };
        if (column.id === "name") result.unshift(entry);
        else result.push(entry);
    }
    for (const entry of defaultLayout()) {
        if (!remaining.has(entry.id)) continue;
        if (entry.id === "name") result.unshift(entry);
        else result.push(entry);
    }
    return result;
}

export function readLayout(key: string): TableLayout {
    try {
        return normalizeLayout(JSON.parse(localStorage.getItem(key) ?? "null"));
    } catch { return defaultLayout(); }
}

export function saveLayout(key: string, columns: TableLayout) {
    try {
        localStorage.setItem(key, JSON.stringify({ version: 1, columns }));
    } catch { /* The in-memory layout is still usable. */ }
}
