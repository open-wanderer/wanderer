import { z } from "zod";
import { trailColumns } from "../trail_table";

const column = z.strictObject({
    id: z.enum(trailColumns.map(c => c.id)),
    visible: z.boolean(),
    width: z.int().optional(),
}).refine(({ id, width }) => {
    const bounds = trailColumns.find(c => c.id === id);
    return bounds && (width === undefined || (width >= bounds.min && width <= bounds.max));
}, "Invalid column width");

export const viewId = z.string().regex(/^[a-z0-9]{15}$/);
export const revision = z.int().positive();
export const revisionQuery = z.string().regex(/^[1-9]\d*$/).transform(Number).pipe(revision);
export const createView = z.strictObject({
    name: z.string().trim().refine(name => name.length > 0 && [...name].length <= 100),
    layout: z.strictObject({
        version: z.literal(1),
        columns: z.array(column).min(1).max(trailColumns.length).refine(columns =>
            columns[0]?.id === "name" && columns[0].visible &&
            new Set(columns.map(c => c.id)).size === columns.length,
        ),
    }),
    is_default: z.boolean().default(false),
});

// PUT replaces the complete view; never silently clear the default flag.
export const replaceView = createView.extend({ revision, is_default: z.boolean() });
export type TrailTableViewInput = z.input<typeof createView>;
export type TrailTableViewUpdate = z.output<typeof replaceView>;
export type TrailTableView = TrailTableViewUpdate & {
    id: string;
    user: string;
    created: string;
    updated: string;
};
