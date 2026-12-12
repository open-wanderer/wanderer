import GPX from "#lib/models/gpx/gpx.ts";
import { hasUsablePosition } from "#lib/models/gpx/waypoint.ts";
import { Trail } from "#lib/models/trail.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import { trackStart, type DisplayRoute } from "#lib/util/track_util.ts";

/**
 * The Trail the summit log table's map draws for a summit log. The map needs
 * the line and a start marker, not measurements, so only the id, the route
 * (the track, or the GPX text when there is no track) and the start position
 * are set.
 */
export function summitLogMapTrail(log: SummitLog, route: DisplayRoute): Trail {
  const mapTrail = new Trail("");
  mapTrail.id = log.id;

  if (route.track) {
    mapTrail.expand!.track = route.track;
    const start = trackStart(route.track);
    if (start) {
      mapTrail.lat = start.lat;
      mapTrail.lon = start.lon;
    }
  } else if (route.gpx_data) {
    try {
      // parse throws on a body that is not GPX.
      const gpx = GPX.parse(route.gpx_data);
      gpx.convertRoutesToTracks();
      const first = gpx.firstTrackWithPositions()?.trkseg
        ?.flatMap((segment) => segment.trkpt ?? [])
        .find(hasUsablePosition);
      mapTrail.expand!.gpx_data = route.gpx_data;
      if (first?.$.lat !== undefined && first.$.lon !== undefined) {
        mapTrail.lat = first.$.lat;
        mapTrail.lon = first.$.lon;
      }
    } catch {
      return mapTrail;
    }
  }
  return mapTrail;
}
