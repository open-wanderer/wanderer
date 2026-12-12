import type {
  ElevationBytesPreview,
  ElevationCollection,
  ElevationCorrection,
  ElevationDirection,
  ElevationFields,
  ElevationRecordState,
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

/**
 * The gain and loss /api/v1/gpx/measure reports for these bytes. "dem" replaces every height with
 * terrain heights; "file" keeps the file's own heights, which is what a save with that
 * elevation_source stores. The 400 field codes of an invalid file arrive in the APIError's
 * `detail`.
 */
export async function elevation_preview_gpx(
  gpx: Blob | string,
  collection: ElevationCollection = "trails",
  direction: ElevationDirection = "dem",
): Promise<ElevationBytesPreview> {
  const params = new URLSearchParams({ collection });
  if (direction === "dem") {
    params.set("elevation_source", "dem");
  }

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

export const ELEVATION_BUSY_RETRY_DELAY_MS = 2000;

export const ELEVATION_BUSY_RETRIES = 3;

let terrainAvailable: Promise<boolean> | null = null;

/**
 * Whether the server can fetch terrain heights, from the features in its NodeInfo. Read once per
 * page load. Never throws: a failure reads as unavailable, so the items stay hidden, and the next
 * call asks again.
 */
export function terrain_available(): Promise<boolean> {
  terrainAvailable ??= fetch("/.well-known/nodeinfo/2.1")
    .then(async (response) => {
      if (!response.ok) {
        throw new Error(`nodeinfo: ${response.status}`);
      }
      const nodeinfo = await response.json();
      return nodeinfo?.metadata?.features?.terrainElevation === true;
    })
    .catch(() => {
      terrainAvailable = null;
      return false;
    });
  return terrainAvailable;
}

/**
 * The elevation state of a stored record. `editable` is the caller's own edit check and must
 * include that the record's author is local, since a federated copy's metrics belong to its
 * origin.
 */
export function elevationRecordState(
  record: ElevationFields,
  editable: boolean,
): ElevationRecordState {
  return {
    correctable: editable && Boolean(record.gpx),
    terrain: record.elevation_dem === true,
    file_heights: record.file_has_elevation === true,
  };
}

/**
 * Records with an expanded author know it; search hits mark a remote author with a domain.
 */
export function hasLocalAuthor(record: { domain?: string; expand?: object }): boolean {
  const author = (record.expand as { author?: { is_local?: boolean } } | undefined)?.author;
  return author ? author.is_local !== false : !record.domain;
}

/**
 * The server needs terrain data only to correct, not to reset, so a Reset stays available without
 * it. null for a terrain-corrected record without file heights: Reset would have nothing to
 * restore.
 */
export function elevationAction(
  state: ElevationRecordState | undefined,
  terrainAvailable: boolean,
): ElevationDirection | null {
  if (!state || !state.correctable) {
    return null;
  }
  if (!state.terrain) {
    return terrainAvailable ? "dem" : null;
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
 * a tie corrects (unlike the ">=" of majorityOfSelectedTrailsArePublic). Without terrain data
 * only a Reset is possible, so only the resettable records apply. `records` may leave out the
 * records the user cannot correct.
 */
export function planElevationBulk(
  ids: string[],
  records: Record<string, ElevationRecordState>,
  terrainAvailable: boolean,
): ElevationBulkPlan | null {
  const correctable = ids.filter((id) => records[id]?.correctable);
  const corrected = correctable.filter((id) => records[id].terrain);
  const direction: ElevationDirection =
    !terrainAvailable || corrected.length > correctable.length / 2 ? "file" : "dem";

  const apply = ids.filter((id) => {
    const state = records[id];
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
