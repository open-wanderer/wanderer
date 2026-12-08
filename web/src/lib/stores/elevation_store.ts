import type {
  ElevationBytesPreview,
  ElevationCollection,
  ElevationCorrection,
  ElevationDirection,
  ElevationPreview,
  ElevationRecordState,
  ElevationStateResponse,
} from "#lib/models/elevation.ts";
import { APIError } from "#lib/util/api_util.ts";

/**
 * No client-side timeout: the server bounds its own terrain wait. Errors carry the backend's code
 * as message, e.g. "no_terrain_data".
 */
export async function elevation_correct(
  collection: ElevationCollection,
  id: string,
  direction: ElevationDirection,
): Promise<ElevationCorrection> {
  const response = await fetch("/api/v1/elevation/correct", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ collection, id, direction }),
  });

  if (!response.ok) {
    const error = await response.json();
    throw new APIError(response.status, error.message, error.detail);
  }

  return (await response.json()) as ElevationCorrection;
}

export async function elevation_preview(
  collection: ElevationCollection,
  id: string,
  direction: ElevationDirection,
): Promise<ElevationPreview> {
  const response = await fetch("/api/v1/elevation/preview", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ collection, id, direction }),
  });

  if (!response.ok) {
    const error = await response.json();
    throw new APIError(response.status, error.message, error.detail);
  }

  return (await response.json()) as ElevationPreview;
}

/**
 * The terrain gain and loss of unsaved bytes, measured by /api/v1/gpx/measure. The 400 field codes
 * of an invalid file arrive in the APIError's `detail`.
 */
export async function elevation_preview_gpx(
  gpx: Blob | string,
  collection: ElevationCollection = "trails",
): Promise<ElevationBytesPreview> {
  const params = new URLSearchParams({ collection, elevation_source: "dem" });

  const response = await fetch("/api/v1/gpx/measure?" + params, {
    method: "POST",
    headers: { "content-type": "application/gpx+xml" },
    body: gpx,
  });

  if (!response.ok) {
    const error = await response.json().catch(() => ({}));
    throw new APIError(response.status, error.message, error.detail);
  }

  const measurement = (await response.json()) as ElevationBytesPreview;
  return {
    elevation_gain: measurement.elevation_gain,
    elevation_loss: measurement.elevation_loss,
  };
}

export function elevationErrorKey(e: unknown): string {
  if (e instanceof APIError && e.message === "no_terrain_data") {
    return "elevation-no-terrain-data";
  }
  return "elevation-update-failed";
}

const ELEVATION_STATE_CHUNK = 100;

export const ELEVATION_BUSY_RETRY_DELAY_MS = 2000;

export const ELEVATION_BUSY_RETRIES = 3;

const TERRAIN_UNAVAILABLE: ElevationStateResponse = {
  terrain_available: false,
  records: {},
};

/**
 * Never throws: any failure, including a 404 from an older server, reads as "terrain unavailable,
 * no records" so the menu item stays hidden.
 */
export async function elevation_state(
  collection: ElevationCollection,
  ids: string[],
): Promise<ElevationStateResponse> {
  if (ids.length === 0) {
    return { ...TERRAIN_UNAVAILABLE, records: {} };
  }

  let terrainAvailable = true;
  const records: Record<string, ElevationRecordState> = {};

  try {
    for (let i = 0; i < ids.length; i += ELEVATION_STATE_CHUNK) {
      const response = await fetch("/api/v1/elevation/state", {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          collection,
          ids: ids.slice(i, i + ELEVATION_STATE_CHUNK),
        }),
      });

      if (!response.ok) {
        return { ...TERRAIN_UNAVAILABLE, records: {} };
      }

      const chunk = (await response.json()) as ElevationStateResponse;
      terrainAvailable = terrainAvailable && chunk.terrain_available === true;
      Object.assign(records, chunk.records);
    }
  } catch {
    return { ...TERRAIN_UNAVAILABLE, records: {} };
  }

  return { terrain_available: terrainAvailable, records };
}

/** null for a terrain-corrected record without file heights: Reset would have nothing to restore. */
export function elevationAction(
  state: ElevationRecordState | undefined,
  terrainAvailable: boolean,
): ElevationDirection | null {
  if (!terrainAvailable || !state || !state.correctable) {
    return null;
  }
  if (!state.terrain) {
    return "dem";
  }
  return state.file_heights ? "file" : null;
}

export interface ElevationBulkPlan {
  direction: ElevationDirection;
  apply: string[];
  skipped: string[];
}

/**
 * "file" only when strictly more than half of the correctable records are terrain-corrected, so
 * a tie corrects (unlike the ">=" of majorityOfSelectedTrailsArePublic).
 */
export function planElevationBulk(
  ids: string[],
  response: ElevationStateResponse,
): ElevationBulkPlan | null {
  if (!response.terrain_available) {
    return null;
  }

  const correctable = ids.filter((id) => response.records[id]?.correctable);
  const corrected = correctable.filter((id) => response.records[id].terrain);
  const direction: ElevationDirection =
    corrected.length > correctable.length / 2 ? "file" : "dem";

  const apply = ids.filter((id) => {
    const state = response.records[id];
    if (!state?.correctable) return false;
    return direction === "dem" ? !state.terrain : state.terrain && state.file_heights;
  });
  if (apply.length === 0) {
    return null;
  }

  const applied = new Set(apply);
  return {
    direction,
    apply,
    skipped: ids.filter((id) => !applied.has(id)),
  };
}

export interface ElevationBulkResult {
  updated: ElevationCorrection[];
  failed: string[];
  skipped: string[];
}

/**
 * Runs one record at a time. server_busy is transient, so that record is retried a few times;
 * any other error fails the record and the run continues.
 */
export async function runElevationBulk(
  plan: ElevationBulkPlan,
  correct: (
    id: string,
    direction: ElevationDirection,
  ) => Promise<ElevationCorrection>,
  onProgress?: (done: number, total: number) => void,
  wait: (ms: number) => Promise<void> = (ms) =>
    new Promise((resolve) => setTimeout(resolve, ms)),
): Promise<ElevationBulkResult> {
  const updated: ElevationCorrection[] = [];
  const failed: string[] = [];
  const total = plan.apply.length;

  for (let i = 0; i < total; i++) {
    const id = plan.apply[i];
    let retries = 0;
    for (;;) {
      try {
        updated.push(await correct(id, plan.direction));
        break;
      } catch (e) {
        const busy = e instanceof APIError && e.message === "server_busy";
        if (busy && retries < ELEVATION_BUSY_RETRIES) {
          retries += 1;
          await wait(ELEVATION_BUSY_RETRY_DELAY_MS);
          continue;
        }
        failed.push(id);
        break;
      }
    }
    onProgress?.(i + 1, total);
  }

  return { updated, failed, skipped: plan.skipped };
}
