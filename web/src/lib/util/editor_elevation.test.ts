import { describe, expect, it } from "vitest";
import de from "#lib/i18n/locales/de.json";
import en from "#lib/i18n/locales/en.json";
import GPX from "#lib/models/gpx/gpx.ts";
import type { ElevationRecordState } from "#lib/models/elevation.ts";
import { Trail } from "#lib/models/trail.ts";
import { Waypoint } from "#lib/models/waypoint.ts";
import { SummitLog } from "#lib/models/summit_log.ts";
import { Tag } from "#lib/models/tag.ts";
import { APIError } from "#lib/util/api_util.ts";
import { routeToStoredGpx } from "./gpx_segment_util";
import {
    editorElevationButton,
    editorStoredElevation,
    elevationPreviewAnswered,
    elevationPreviewStarted,
    elevationRouteChanged,
    elevationSaveErrorKey,
    elevationSaved,
    elevationTicketCurrent,
    elevationUnstaged,
    formAfterRefusedSave,
    isElevationSaveError,
    newElevationSession,
    pendingUploadGpx,
    previewTarget,
    type EditorElevationInput,
    type EditorElevationStage,
} from "./editor_elevation";

function record(overrides: Partial<ElevationRecordState> = {}): ElevationRecordState {
    return { correctable: true, terrain: false, file_heights: true, ...overrides };
}

function input(overrides: Partial<EditorElevationInput> = {}): EditorElevationInput {
    return {
        terrainAvailable: true,
        stored: record(),
        storedHoldsRoute: true,
        hasRoute: true,
        stage: null,
        ...overrides,
    };
}

const demStage: EditorElevationStage = { source: "dem", restore: { gain: 120, loss: 110 } };
const fileStage: EditorElevationStage = { source: "file", restore: { gain: 300, loss: 290 } };

describe("editorElevationButton", () => {
    it("hides Recalculate without terrain data", () => {
        expect(editorElevationButton(input({ terrainAvailable: false }))).toEqual({ kind: "hidden" });
        expect(
            editorElevationButton(
                input({ terrainAvailable: false, stored: null, storedHoldsRoute: false }),
            ),
        ).toEqual({ kind: "hidden" });
        expect(
            editorElevationButton(
                input({
                    terrainAvailable: false,
                    stored: record({ terrain: true, file_heights: true }),
                    storedHoldsRoute: false,
                }),
            ),
        ).toEqual({ kind: "hidden" });
    });

    it("offers Reset without terrain data", () => {
        expect(
            editorElevationButton(
                input({
                    terrainAvailable: false,
                    stored: record({ terrain: true, file_heights: true }),
                }),
            ),
        ).toEqual({ kind: "reset", action: "stage-file", disabled: false });
    });

    it("keeps an unstage without terrain data", () => {
        expect(editorElevationButton(input({ terrainAvailable: false, stage: demStage }))).toEqual({
            kind: "reset",
            action: "unstage",
            disabled: false,
        });
        expect(
            editorElevationButton(
                input({
                    terrainAvailable: false,
                    stored: record({ terrain: true, file_heights: true }),
                    stage: fileStage,
                }),
            ),
        ).toEqual({ kind: "recalculate", action: "unstage", disabled: false });
    });

    it("is hidden for a stored record that is not correctable", () => {
        expect(editorElevationButton(input({ stored: record({ correctable: false }) }))).toEqual({
            kind: "hidden",
        });
    });

    it("offers Recalculate on a stored trail that is not terrain-corrected", () => {
        expect(editorElevationButton(input())).toEqual({
            kind: "recalculate",
            action: "stage-dem",
            disabled: false,
        });
    });

    it("disables Recalculate when the route has no track points", () => {
        expect(editorElevationButton(input({ hasRoute: false }))).toEqual({
            kind: "recalculate",
            action: "stage-dem",
            disabled: true,
        });
    });

    it("offers Reset (to the file) on a stored correction whose file has heights", () => {
        expect(
            editorElevationButton(input({ stored: record({ terrain: true, file_heights: true }) })),
        ).toEqual({ kind: "reset", action: "stage-file", disabled: false });
    });

    it("is hidden for a stored correction whose file has no heights", () => {
        expect(
            editorElevationButton(input({ stored: record({ terrain: true, file_heights: false }) })),
        ).toEqual({ kind: "hidden" });
    });

    it("offers Recalculate again once the route is no longer the stored one", () => {
        expect(
            editorElevationButton(
                input({ stored: record({ terrain: true, file_heights: true }), storedHoldsRoute: false }),
            ),
        ).toEqual({ kind: "recalculate", action: "stage-dem", disabled: false });
    });

    it("turns a staged terrain change into Reset that unstages", () => {
        expect(editorElevationButton(input({ stage: demStage }))).toEqual({
            kind: "reset",
            action: "unstage",
            disabled: false,
        });
    });

    it("turns a staged file change into Recalculate that unstages", () => {
        expect(
            editorElevationButton(
                input({ stored: record({ terrain: true, file_heights: true }), stage: fileStage }),
            ),
        ).toEqual({ kind: "recalculate", action: "unstage", disabled: false });
    });

    it("keeps an unstage enabled even when the route has no track points", () => {
        expect(editorElevationButton(input({ stage: demStage, hasRoute: false }))).toEqual({
            kind: "reset",
            action: "unstage",
            disabled: false,
        });
    });

    it("offers Recalculate on a trail that is not stored yet", () => {
        expect(
            editorElevationButton(input({ stored: null, storedHoldsRoute: false })),
        ).toEqual({ kind: "recalculate", action: "stage-dem", disabled: false });
        expect(
            editorElevationButton(input({ stored: null, storedHoldsRoute: false, hasRoute: false })),
        ).toEqual({ kind: "recalculate", action: "stage-dem", disabled: true });
    });
});

describe("the preview session", () => {
    it("starts at revision 0, request 0 and no stage", () => {
        expect(newElevationSession()).toEqual({ revision: 0, request: 0, stage: null });
    });

    it("accepts the answer of its own preview", () => {
        const { session, ticket } = elevationPreviewStarted(newElevationSession());
        expect(session).toEqual({ revision: 0, request: 1, stage: null });
        expect(ticket).toEqual({ revision: 0, request: 1 });
        expect(elevationTicketCurrent(session, ticket)).toBe(true);

        const answered = elevationPreviewAnswered(session, ticket, demStage);
        expect(answered).toEqual({ revision: 0, request: 1, stage: demStage });
    });

    it("ignores the answer of a preview that a later click replaced", () => {
        const first = elevationPreviewStarted(newElevationSession());
        const second = elevationPreviewStarted(first.session);

        expect(elevationTicketCurrent(second.session, first.ticket)).toBe(false);
        expect(elevationTicketCurrent(second.session, second.ticket)).toBe(true);
        expect(elevationPreviewAnswered(second.session, first.ticket, demStage)).toBeNull();
        expect(elevationPreviewAnswered(second.session, second.ticket, demStage)).toEqual({
            revision: 0,
            request: 2,
            stage: demStage,
        });
    });

    it("ignores an answer that arrives after a route change", () => {
        const started = elevationPreviewStarted(newElevationSession());
        const changed = elevationRouteChanged(started.session);

        expect(elevationTicketCurrent(changed, started.ticket)).toBe(false);
        expect(elevationPreviewAnswered(changed, started.ticket, demStage)).toBeNull();
    });

    it("drops a staged choice on a route change without mutating the old session", () => {
        const staged = { revision: 3, request: 5, stage: demStage };
        const changed = elevationRouteChanged(staged);

        expect(changed).toEqual({ revision: 4, request: 5, stage: null });
        expect(staged).toEqual({ revision: 3, request: 5, stage: demStage });
    });

    it("hands back the restore numbers on unstage and invalidates running previews", () => {
        const staged = { revision: 1, request: 2, stage: demStage };
        const started = elevationPreviewStarted(staged);
        const { session, restore } = elevationUnstaged(started.session);

        expect(restore).toEqual({ gain: 120, loss: 110 });
        expect(session.stage).toBeNull();
        expect(elevationPreviewAnswered(session, started.ticket, fileStage)).toBeNull();
        expect(staged.stage).toBe(demStage);
    });

    it("has nothing to restore when unstaging without a stage", () => {
        const { session, restore } = elevationUnstaged(newElevationSession());
        expect(restore).toBeNull();
        expect(session).toEqual({ revision: 0, request: 1, stage: null });
    });

    it("clears the stage on save and ignores a preview that started before it", () => {
        const staged = { revision: 0, request: 1, stage: demStage };
        const started = elevationPreviewStarted(staged);
        const saved = elevationSaved(started.session);

        expect(saved.stage).toBeNull();
        expect(elevationTicketCurrent(saved, started.ticket)).toBe(false);
        expect(elevationPreviewAnswered(saved, started.ticket, demStage)).toBeNull();
        expect(staged.stage).toBe(demStage);
    });
});

const routeGpx = `<gpx><trk><trkseg><trkpt lat="47.0" lon="11.0"/><trkpt lat="47.1" lon="11.1"/></trkseg></trk></gpx>`;

describe("previewTarget", () => {
    const upload = new Blob([routeGpx], { type: "text/xml" });

    it("previews the pending upload bytes for stage-dem, whatever the stored record holds", () => {
        for (const holdsRoute of [true, false]) {
            for (const stored of [routeGpx, null]) {
                const target = previewTarget("stage-dem", upload, holdsRoute, stored);
                expect(target.kind).toBe("bytes");
                expect(target.kind === "bytes" && target.gpx).toBe(upload);
                expect(target.kind === "bytes" && target.direction).toBe("dem");
            }
        }
    });

    it("previews the stored file's terrain numbers for stage-dem without a pending upload", () => {
        const target = previewTarget("stage-dem", null, true, routeGpx);
        expect(target).toEqual({ kind: "bytes", gpx: routeGpx, direction: "dem" });

        const stored = new Blob([routeGpx]);
        const blobTarget = previewTarget("stage-dem", null, true, stored);
        expect(blobTarget.kind === "bytes" && blobTarget.gpx).toBe(stored);
    });

    it("previews the stored file's own numbers for stage-file, even with a pending upload", () => {
        const target = previewTarget("stage-file", upload, true, routeGpx);
        expect(target).toEqual({ kind: "bytes", gpx: routeGpx, direction: "file" });
    });

    it("has nothing to preview without a stored route or stored bytes", () => {
        expect(previewTarget("stage-file", null, false, routeGpx)).toEqual({ kind: "none" });
        expect(previewTarget("stage-dem", null, false, routeGpx)).toEqual({ kind: "none" });
        for (const action of ["stage-file", "stage-dem"] as const) {
            expect(previewTarget(action, null, true, null)).toEqual({ kind: "none" });
            expect(previewTarget(action, null, true, "")).toEqual({ kind: "none" });
        }
    });

    it("has nothing to preview for unstage", () => {
        expect(previewTarget("unstage", upload, true, routeGpx)).toEqual({ kind: "none" });
        expect(previewTarget("unstage", null, true, routeGpx)).toEqual({ kind: "none" });
    });
});

describe("pendingUploadGpx", () => {
    const picked = new File(["<gpx/>"], "walk.gpx", { type: "application/gpx+xml" });

    function uploadInput(overrides: Partial<Parameters<typeof pendingUploadGpx>[0]> = {}) {
        return {
            routeGpx,
            overwriteGPX: false,
            unsavedNewTrail: false,
            pickedFile: null,
            routeHasTrackPoints: true,
            ...overrides,
        };
    }

    it("uploads the picked file itself when the route was not overwritten", () => {
        expect(pendingUploadGpx(uploadInput({ pickedFile: picked }))).toBe(picked);
    });

    it("uploads the route as text/xml when it was overwritten", async () => {
        const blob = pendingUploadGpx(uploadInput({ overwriteGPX: true, pickedFile: picked }));
        expect(blob).not.toBe(picked);
        expect(blob?.type).toBe("text/xml");
        expect(await blob?.text()).toBe(routeGpx);
    });

    it("uploads the route of an unsaved new trail that has track points and no picked file", async () => {
        const blob = pendingUploadGpx(uploadInput({ unsavedNewTrail: true }));
        expect(blob?.type).toBe("text/xml");
        expect(await blob?.text()).toBe(routeGpx);
    });

    it("uploads nothing for an unsaved new trail without track points", () => {
        expect(pendingUploadGpx(uploadInput({ unsavedNewTrail: true, routeHasTrackPoints: false }))).toBeNull();
    });

    it("keeps the picked file of an unsaved new trail", () => {
        expect(pendingUploadGpx(uploadInput({ unsavedNewTrail: true, pickedFile: picked }))).toBe(picked);
    });

    it("falls back to the picked file, or nothing, for an empty or missing route", () => {
        expect(pendingUploadGpx(uploadInput({ routeGpx: "", overwriteGPX: true, pickedFile: picked }))).toBe(picked);
        expect(pendingUploadGpx(uploadInput({ routeGpx: undefined, overwriteGPX: true }))).toBeNull();
    });

    it("gives the preview and the save the same bytes", async () => {
        const input = uploadInput({ overwriteGPX: true });
        const preview = pendingUploadGpx(input);
        const save = pendingUploadGpx(input);
        expect(await preview?.text()).toBe(await save?.text());

        const pickedInput = uploadInput({ pickedFile: picked });
        expect(pendingUploadGpx(pickedInput)).toBe(pendingUploadGpx(pickedInput));
    });
});

describe("routeToStoredGpx determinism", () => {
    const multiLegGpx = `<gpx><trk>` +
        `<trkseg><trkpt lat="47.0" lon="11.0"/><trkpt lat="47.1" lon="11.1"/><trkpt lat="47.2" lon="11.2"/></trkseg>` +
        `<trkseg><trkpt lat="47.2" lon="11.2"/><trkpt lat="47.3" lon="11.3"/></trkseg>` +
        `</trk></gpx>`;

    it("returns identical strings for the same route on two calls", () => {
        const route = GPX.parse(multiLegGpx);
        expect(route).not.toBeInstanceOf(Error);
        const gpx = route as GPX;
        expect(routeToStoredGpx(gpx)).toBe(routeToStoredGpx(gpx));
        expect(routeToStoredGpx(GPX.parse(multiLegGpx) as GPX)).toBe(routeToStoredGpx(GPX.parse(multiLegGpx) as GPX));
    });
});

describe("editorStoredElevation", () => {
    const state = { correctable: false, terrain: false, file_heights: false };

    it("treats a local author's trail without a GPX like a new trail", () => {
        expect(editorStoredElevation(state, { gpx: "" }, true)).toBeNull();
        expect(editorStoredElevation(state, {}, true)).toBeNull();
    });

    it("keeps the stored state of a trail with a GPX", () => {
        const stored = { ...state, correctable: true };
        expect(editorStoredElevation(stored, { gpx: "walk.gpx" }, true)).toBe(stored);
    });

    it("keeps a remote author's trail uncorrectable", () => {
        expect(editorStoredElevation(state, {}, false)).toBe(state);
    });

    it("leaves a trail that is not stored as it is", () => {
        expect(editorStoredElevation(null, {}, true)).toBeNull();
    });

    it("lets a route drawn for a stored trail without a GPX be corrected on save", () => {
        const button = editorElevationButton({
            terrainAvailable: true,
            stored: editorStoredElevation(state, { gpx: "" }, true),
            storedHoldsRoute: false,
            hasRoute: true,
            stage: null,
        });
        expect(button).toEqual({ kind: "recalculate", action: "stage-dem", disabled: false });
    });
});

describe("isElevationSaveError", () => {
    const codes = [
        "remote_record",
        "no_gpx",
        "gpx_unusable",
        "no_file_heights",
        "no_terrain_data",
        "correction_in_progress",
        "terrain_failed",
        "terrain_unavailable",
        "server_busy",
        "gpx_changed",
        "record_changed",
    ];

    it.each(codes)("is true for an APIError carrying %s", (code) => {
        expect(isElevationSaveError(new APIError(503, code))).toBe(true);
    });

    it("is false for other refusals and for anything that is not an APIError", () => {
        expect(isElevationSaveError(new APIError(400, "validation_gpx_malformed"))).toBe(false);
        expect(isElevationSaveError(new APIError(400, "invalid_request"))).toBe(false);
        expect(isElevationSaveError(new APIError(500, undefined as unknown as string))).toBe(false);
        expect(isElevationSaveError(new Error("server_busy"))).toBe(false);
        expect(isElevationSaveError(undefined)).toBe(false);
        expect(isElevationSaveError("server_busy")).toBe(false);
    });
});

describe("formAfterRefusedSave", () => {
    function formTrail(): Trail {
        const form = new Trail("Edited name", {
            id: "trail0000000001",
            elevation_gain: 700,
            elevation_loss: 650,
            photos: ["new.jpg"],
            gpx_data: "<gpx>edited</gpx>",
            tags: [new Tag("alpine")],
            waypoints: [new Waypoint(1, 2, { id: "wpclient0000001", name: "client" })],
            summit_logs: [new SummitLog("2026-01-01", { id: "logold000000001" })],
        });
        form.tags = ["tagold000000001"];
        return form;
    }

    function reloadedTrail(): Trail {
        const reloaded = new Trail("Stored name", {
            id: "trail0000000001",
            elevation_gain: 100,
            elevation_loss: 90,
            photos: ["stored.jpg"],
            gpx_data: "<gpx>stored</gpx>",
            tags: [new Tag("stored")],
            waypoints: [new Waypoint(1, 2, { id: "wpserver0000001", name: "server" })],
            summit_logs: [new SummitLog("2026-02-02", { id: "logserver00001" })],
        });
        reloaded.tags = ["tagstored000001"];
        return reloaded;
    }

    it("takes the waypoints and summit logs from the reloaded trail", () => {
        const reloaded = reloadedTrail();

        const merged = formAfterRefusedSave(formTrail(), reloaded);

        expect(merged.expand?.waypoints_via_trail).toEqual(reloaded.expand?.waypoints_via_trail);
        expect(merged.expand?.summit_logs_via_trail).toEqual(reloaded.expand?.summit_logs_via_trail);
    });

    it("keeps every other field of the form", () => {
        const form = formTrail();

        const merged = formAfterRefusedSave(form, reloadedTrail());

        expect(merged.name).toBe("Edited name");
        expect(merged.elevation_gain).toBe(700);
        expect(merged.elevation_loss).toBe(650);
        expect(merged.photos).toEqual(["new.jpg"]);
        expect(merged.tags).toEqual(["tagold000000001"]);
        expect(merged.expand?.tags).toEqual(form.expand?.tags);
        expect(merged.expand?.gpx_data).toBe("<gpx>edited</gpx>");
    });

    it("uses empty arrays when the reloaded trail has no related records", () => {
        const reloaded = reloadedTrail();
        delete reloaded.expand!.waypoints_via_trail;
        delete reloaded.expand!.summit_logs_via_trail;

        const merged = formAfterRefusedSave(formTrail(), reloaded);

        expect(merged.expand?.waypoints_via_trail).toEqual([]);
        expect(merged.expand?.summit_logs_via_trail).toEqual([]);
    });

    it("mutates neither input", () => {
        const form = formTrail();
        const reloaded = reloadedTrail();
        const formBefore = structuredClone(form);
        const reloadedBefore = structuredClone(reloaded);

        const merged = formAfterRefusedSave(form, reloaded);
        merged.expand!.waypoints_via_trail!.push(new Waypoint(3, 4));

        expect(form).toEqual(formBefore);
        expect(reloaded).toEqual(reloadedBefore);
        expect(merged).not.toBe(form);
    });
});

describe("elevationSaveErrorKey", () => {
    it("names a refused Reset", () => {
        expect(elevationSaveErrorKey("file", true)).toBe("elevation-reset-save-failed");
        expect(elevationSaveErrorKey("file", false)).toBe("elevation-reset-save-reload-required");
    });

    it("keeps the terrain text for a refused terrain choice", () => {
        expect(elevationSaveErrorKey("dem", true)).toBe("elevation-save-failed");
        expect(elevationSaveErrorKey("dem", false)).toBe("elevation-save-reload-required");
        expect(elevationSaveErrorKey(undefined, true)).toBe("elevation-save-failed");
        expect(elevationSaveErrorKey(undefined, false)).toBe("elevation-save-reload-required");
    });

    it("uses keys that exist in en and de", () => {
        for (const source of ["dem", "file", undefined] as const) {
            for (const reloaded of [true, false]) {
                const key = elevationSaveErrorKey(source, reloaded);
                expect((en as Record<string, unknown>)[key]).toEqual(expect.any(String));
                expect((de as Record<string, unknown>)[key]).toEqual(expect.any(String));
            }
        }
    });
});
