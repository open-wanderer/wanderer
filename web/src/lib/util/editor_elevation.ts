import type { ElevationDirection, ElevationRecordState } from "#lib/models/elevation.ts";
import type { Trail } from "#lib/models/trail.ts";
import { APIError } from "#lib/util/api_util.ts";

/**
 * Rules of the trail editor's elevation panel, kept free of stores and fetch so they can be
 * unit tested.
 */

/** A choice the user made in the editor and has not saved yet. */
export interface EditorElevationStage {
  /** Which heights the next save takes its numbers from. */
  source: ElevationDirection;
  /** The editor's gain and loss before the choice, put back when the choice is undone. */
  restore: { gain: number; loss: number };
}

export interface EditorElevationInput {
  terrainAvailable: boolean;
  /** null for a trail that is not stored yet. */
  stored: ElevationRecordState | null;
  /** The stored record holds exactly the route being edited (no change or picked file waiting). */
  storedHoldsRoute: boolean;
  hasRoute: boolean;
  stage: EditorElevationStage | null;
}

export type EditorElevationAction = "stage-dem" | "stage-file" | "unstage";

export type EditorElevationButton =
  | { kind: "hidden" }
  | { kind: "recalculate" | "reset"; action: EditorElevationAction; disabled: boolean };

/**
 * The stored record's elevation state as the editor's rules see it. A local author's trail
 * without a stored GPX counts as not stored: a route drawn or picked for it is new, as on a new
 * trail, and the save uploads it.
 */
export function editorStoredElevation(
  stored: ElevationRecordState | null,
  record: { gpx?: string },
  localAuthor: boolean,
): ElevationRecordState | null {
  return stored && localAuthor && !record.gpx ? null : stored;
}

/**
 * Hidden for a stored terrain correction whose file has no heights of its own, since Reset
 * would have nothing to go back to. A staged choice counts as the current state. Only
 * Recalculate needs terrain data: the stage-file preview measures the stored file without
 * terrain, through /gpx/measure.
 */
export function editorElevationButton(input: EditorElevationInput): EditorElevationButton {
  if (input.stored && !input.stored.correctable) {
    return { kind: "hidden" };
  }
  if (input.stage) {
    return {
      kind: input.stage.source === "dem" ? "reset" : "recalculate",
      action: "unstage",
      disabled: false,
    };
  }
  if (input.stored && input.storedHoldsRoute && input.stored.terrain) {
    return input.stored.file_heights
      ? { kind: "reset", action: "stage-file", disabled: false }
      : { kind: "hidden" };
  }
  if (!input.terrainAvailable) {
    return { kind: "hidden" };
  }
  return { kind: "recalculate", action: "stage-dem", disabled: !input.hasRoute };
}

/**
 * `revision` counts route changes, `request` counts previews, unstages and saves; a preview
 * answer is only taken while both still match its ticket.
 */
export interface EditorElevationSession {
  revision: number;
  request: number;
  stage: EditorElevationStage | null;
}

export interface ElevationPreviewTicket {
  revision: number;
  request: number;
}

export function newElevationSession(): EditorElevationSession {
  return { revision: 0, request: 0, stage: null };
}

export function elevationPreviewStarted(s: EditorElevationSession): {
  session: EditorElevationSession;
  ticket: ElevationPreviewTicket;
} {
  const session = { ...s, request: s.request + 1 };
  return { session, ticket: { revision: session.revision, request: session.request } };
}

export function elevationTicketCurrent(
  s: EditorElevationSession,
  ticket: ElevationPreviewTicket,
): boolean {
  return ticket.revision === s.revision && ticket.request === s.request;
}

/** Null when the answer is stale and must be ignored. */
export function elevationPreviewAnswered(
  s: EditorElevationSession,
  ticket: ElevationPreviewTicket,
  stage: EditorElevationStage,
): EditorElevationSession | null {
  if (!elevationTicketCurrent(s, ticket)) {
    return null;
  }
  return { ...s, stage };
}

export function elevationUnstaged(s: EditorElevationSession): {
  session: EditorElevationSession;
  restore: { gain: number; loss: number } | null;
} {
  return {
    session: { ...s, request: s.request + 1, stage: null },
    restore: s.stage ? { ...s.stage.restore } : null,
  };
}

/**
 * Restore numbers are not returned because a route change sets the route's own numbers.
 */
export function elevationRouteChanged(s: EditorElevationSession): EditorElevationSession {
  return { ...s, revision: s.revision + 1, stage: null };
}

export function elevationSaved(s: EditorElevationSession): EditorElevationSession {
  return { ...s, request: s.request + 1, stage: null };
}

export type ElevationPreviewTarget =
  | { kind: "bytes"; gpx: Blob | string; direction: ElevationDirection }
  | { kind: "none" };

/**
 * Pending upload bytes win for stage-dem, since the next save uploads them. Otherwise the stored
 * file is sent as it is, and only while the stored record holds the route: the save measures that
 * file, so a file regenerated from the route could preview other numbers.
 */
export function previewTarget(
  action: EditorElevationAction,
  pendingUpload: Blob | null,
  storedHoldsRoute: boolean,
  storedGpx: Blob | string | null,
): ElevationPreviewTarget {
  if (action === "stage-dem" && pendingUpload) {
    return { kind: "bytes", gpx: pendingUpload, direction: "dem" };
  }
  if ((action === "stage-dem" || action === "stage-file") && storedHoldsRoute && storedGpx) {
    return {
      kind: "bytes",
      gpx: storedGpx,
      direction: action === "stage-dem" ? "dem" : "file",
    };
  }
  return { kind: "none" };
}

export interface PendingUploadInput {
  /** The stored form of the route being edited (routeToStoredGpx), if there is one. */
  routeGpx: string | undefined;
  overwriteGPX: boolean;
  unsavedNewTrail: boolean;
  pickedFile: File | Blob | null;
  routeHasTrackPoints: boolean;
}

/**
 * The bytes a save uploads. The save and the elevation preview both use it so they measure the
 * same file.
 */
export function pendingUploadGpx(input: PendingUploadInput): File | Blob | null {
  if (
    input.routeGpx &&
    (input.overwriteGPX ||
      (input.unsavedNewTrail && !input.pickedFile && input.routeHasTrackPoints))
  ) {
    return new Blob([input.routeGpx], { type: "text/xml" });
  }
  return input.pickedFile;
}

/**
 * Refusals of the save hook's terrain step. They arrive on the trail request, after the save's
 * waypoints and summit logs were already written.
 */
const ELEVATION_SAVE_CODES: ReadonlySet<string> = new Set([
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
]);

export function isElevationSaveError(e: unknown): boolean {
  return e instanceof APIError && ELEVATION_SAVE_CODES.has(e.message);
}

/**
 * The message for a refusal of the save hook's terrain step. The refusal arrives on the trail
 * request of a save that sent this elevation_source; `reloaded` tells whether the waypoints and
 * summit logs that save wrote could be reloaded.
 */
export function elevationSaveErrorKey(
  source: ElevationDirection | undefined,
  reloaded: boolean,
): string {
  if (source === "file") {
    return reloaded ? "elevation-reset-save-failed" : "elevation-reset-save-reload-required";
  }
  return reloaded ? "elevation-save-failed" : "elevation-save-reload-required";
}

/**
 * Takes waypoints and summit logs from the reloaded trail, because the refused save already wrote
 * them; everything else, tags included, stays as the form has it.
 */
export function formAfterRefusedSave<T extends Trail>(form: T, reloaded: Trail): T {
  return {
    ...form,
    expand: {
      ...form.expand,
      waypoints_via_trail: [...(reloaded.expand?.waypoints_via_trail ?? [])],
      summit_logs_via_trail: [...(reloaded.expand?.summit_logs_via_trail ?? [])],
    },
  };
}

/**
 * Null when the reload failed. A retry is only safe on the reloaded baseline: on the old one it
 * would create the added waypoints and summit logs a second time.
 *
 * getForm is read after the reload, because the form stays editable while it runs.
 */
export async function recoverFromRefusedSave<T extends Trail>(
  getForm: () => T,
  reload: () => Promise<Trail>,
  attempts = 2,
  delayMs = 500,
): Promise<T | null> {
  for (let attempt = 0; attempt < attempts; attempt++) {
    if (attempt > 0 && delayMs > 0) {
      await new Promise((resolve) => setTimeout(resolve, delayMs));
    }
    try {
      const reloaded = await reload();
      return formAfterRefusedSave(getForm(), reloaded);
    } catch (reloadError) {
      console.error(reloadError);
    }
  }
  return null;
}
