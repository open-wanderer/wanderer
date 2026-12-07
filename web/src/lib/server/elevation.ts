import type {
  ElevationCollection,
  ElevationCorrectRequest,
  ElevationCorrection,
  ElevationPreview,
  ElevationPreviewRequest,
  ElevationStateResponse,
} from "#lib/models/elevation.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * No timeout: the Go route bounds its own Valhalla wait, and a shorter proxy bound would report
 * a failure for a record that changes a moment later.
 */
export async function sendElevationCorrection(
  event: RequestEvent,
  body: ElevationCorrectRequest,
): Promise<ElevationCorrection> {
  return event.locals.pb.send<ElevationCorrection>("/elevation/correct", {
    method: "POST",
    body,
    fetch: event.fetch,
  });
}

/** No timeout, for the reason given at sendElevationCorrect. */
export async function sendElevationPreview(
  event: RequestEvent,
  body: ElevationPreviewRequest,
): Promise<ElevationPreview> {
  return event.locals.pb.send<ElevationPreview>("/elevation/preview", {
    method: "POST",
    body,
    fetch: event.fetch,
  });
}

/** No timeout, for the reason given at sendElevationCorrect. */
export async function sendElevationPreviewGpx(
  event: RequestEvent,
  gpx: Uint8Array | Blob,
  collection: ElevationCollection,
): Promise<ElevationPreview> {
  return event.locals.pb.send<ElevationPreview>("/elevation/preview/gpx", {
    method: "POST",
    headers: { "content-type": "application/gpx+xml" },
    body: gpx,
    query: { collection },
    fetch: event.fetch,
  });
}

/** At most 100 ids per call. */
export async function fetchElevationState(
  event: RequestEvent,
  collection: ElevationCollection,
  ids: string[],
): Promise<ElevationStateResponse> {
  return event.locals.pb.send<ElevationStateResponse>("/elevation/state", {
    method: "POST",
    body: { collection, ids },
    fetch: event.fetch,
  });
}
