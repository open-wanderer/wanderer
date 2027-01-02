export const trailColumns = [
    { id: "name", label: "name", width: 280, min: 128, max: 640 },
    { id: "distance", label: "distance", width: 128, min: 96, max: 400 },
    { id: "duration", label: "duration", width: 128, min: 96, max: 400 },
    { id: "difficulty", label: "difficulty", width: 168, min: 96, max: 400 },
    { id: "elevation_gain", label: "elevation-gain", width: 112, min: 80, max: 400 },
    { id: "like_count", label: "likes", width: 100, min: 72, max: 400 },
    { id: "created", label: "creation-date", width: 160, min: 112, max: 400 },
    { id: "date", label: "date", width: 140, min: 112, max: 400 },
] as const;

export type TrailColumn = typeof trailColumns[number];
export type ColumnId = TrailColumn["id"];
export type ColumnWidths = Partial<Record<ColumnId, number>>;
export const selectionWidth = 48;
// Compute the flexible name from the default layout. A manual resize must
// move the grabbed edge, even when the table previously filled the viewport.
const defaultOtherWidth = trailColumns.slice(1).reduce((sum, column) => sum + column.width, selectionWidth);

export function clampWidth(column: TrailColumn, width: number) {
    return Math.max(column.min, Math.min(column.max, Math.round(width)));
}

// Only an unsized name can absorb unused space. Explicit sizes are preferences:
// narrowing the viewport should never overwrite the desktop layout.
export function renderedWidths(widths: ColumnWidths, available: number) {
    const result = trailColumns.map(column => widths[column.id] ?? column.width);
    if (available > 0) {
        const remaining = available - defaultOtherWidth;
        const name = widths.name ?? Math.min(trailColumns[0].max, Math.max(result[0], remaining));
        result[0] = Math.min(name, Math.floor(available * 0.45));
    }
    return result;
}

export function layoutKey(userId?: string) {
    return `trailTableLayout:${userId ? `user:${userId}` : "guest"}`;
}

export function readWidths(key: string): ColumnWidths {
    const widths: ColumnWidths = {};
    try {
        const layout = JSON.parse(localStorage.getItem(key) ?? "null");
        if (layout?.version !== 1 || !Array.isArray(layout.columns)) return widths;
        for (const column of trailColumns) {
            const width = layout.columns.find((item: unknown) =>
                item && typeof item === "object" && "id" in item && item.id === column.id
            )?.width;
            if (Number.isFinite(width) && width > 0) widths[column.id] = clampWidth(column, width);
        }
    } catch { /* Invalid or unavailable storage: keep defaults. */ }
    return widths;
}

export function saveWidths(key: string, widths: ColumnWidths) {
    try {
        const columns = trailColumns.map(({ id }) => ({ id, visible: true, width: widths[id] }));
        localStorage.setItem(key, JSON.stringify({ version: 1, columns }));
    } catch { /* The in-memory layout is still usable. */ }
}
