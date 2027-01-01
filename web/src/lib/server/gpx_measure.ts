import type { GpxMeasureCollection, GpxMeasurement } from "#lib/models/gpx_measurement.ts";
import type { RequestEvent } from "@sveltejs/kit";

/**
 * Asks the Go backend what a save of this GPX would store, without saving it. No timeout: with
 * elevationSource "dem" the backend bounds its own Valhalla wait.
 * Errors stay ClientResponseErrors so the caller can pass them to handleError.
 */
export async function measureGpx(
  event: RequestEvent,
  gpx: Uint8Array<ArrayBuffer> | Blob | string,
  options: {
    collection: GpxMeasureCollection;
    filename?: string;
    elevationSource?: "dem";
  },
): Promise<GpxMeasurement> {
  const query: Record<string, string> = { collection: options.collection };
  if (options.filename) {
    query.filename = options.filename;
  }
  if (options.elevationSource) {
    query.elevation_source = options.elevationSource;
  }

  return event.locals.pb.send<GpxMeasurement>("/gpx/measure", {
    method: "POST",
    headers: { "content-type": "application/gpx+xml" },
    // The SDK walks every own key of an object body while it looks for file
    // fields, which for a typed array means one step per byte. A Blob is
    // passed through as it is.
    body: gpx instanceof Uint8Array ? new Blob([gpx], { type: "application/gpx+xml" }) : gpx,
    query,
    fetch: event.fetch,
  });
}
