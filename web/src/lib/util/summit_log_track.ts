import { Trail } from "#lib/models/trail.ts";
import type { SummitLog } from "#lib/models/summit_log.ts";
import { trackStart, type TrackCollection } from "#lib/util/track_util.ts";

/**
 * The Trail the summit log table's map draws for a summit log. The map needs
 * the line and a start marker, not measurements, so only the id, the track
 * and the start position are set.
 */
export function summitLogMapTrail(log: SummitLog, track: TrackCollection | undefined): Trail {
  const mapTrail = new Trail("");
  mapTrail.id = log.id;
  mapTrail.expand!.track = track;

  const start = track ? trackStart(track) : undefined;
  if (start) {
    mapTrail.lat = start.lat;
    mapTrail.lon = start.lon;
  }
  return mapTrail;
}
