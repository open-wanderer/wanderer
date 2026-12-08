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
 * Switches a stored record between terrain and file heights with an update that sends only
 * elevation_source; the record's update rule applies. No timeout: the backend bounds its own
 * Valhalla wait, and a shorter proxy bound would report a failure for a record that changes a
 * moment later.
 */
export async function sendElevationCorrection(
  event: RequestEvent,
  body: ElevationCorrectRequest,
): Promise<ElevationCorrection> {
  const record = await event.locals.pb
    .collection(body.collection)
    .update<ElevationCorrection>(
      body.id,
      { elevation_source: body.direction },
      { fields: "id,elevation_gain,elevation_loss", fetch: event.fetch },
    );
  return {
    id: record.id,
    elevation_gain: record.elevation_gain,
    elevation_loss: record.elevation_loss,
  };
}

/** No timeout, for the reason given at sendElevationCorrection. */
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
