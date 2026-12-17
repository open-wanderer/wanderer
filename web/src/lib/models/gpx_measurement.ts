import { Trail } from "#lib/models/trail.ts";
import { Waypoint } from "#lib/models/waypoint.ts";
import { icons } from "#lib/util/icon_util.ts";
import cryptoRandomString from "crypto-random-string";

export type GpxMeasureCollection = "trails" | "summit_logs";

export interface GpxMeasurementWaypoint {
  lat: number;
  lon: number;
  name: string;
  description: string;
  icon: string;
}

/** The JSON of POST /gpx/measure (db/services/gpxmeasure Measurement), key for key. */
export interface GpxMeasurement {
  name: string;
  description: string;
  date: string;
  lat: number;
  lon: number;
  distance: number;
  duration: number;
  elevation_gain: number;
  elevation_loss: number;
  min_lat: number;
  max_lat: number;
  min_lon: number;
  max_lon: number;
  bounding_box_diagonal: number;
  point_count: number;
  has_elevation: boolean;
  elevation_source: "file" | "dem" | "none";
  waypoints: GpxMeasurementWaypoint[];
  /** The file's track <type>, such as "running", or "" when it has none. */
  activity_type?: string;
}

/** Builds the trail the editor fills in for a new file from what the server measured. */
export function trailFromMeasurement(m: GpxMeasurement): Trail {
  const trail = new Trail("");
  // Easy is a manual-editor default, not a rating inferred from the file.
  trail.difficulty = undefined;

  trail.name = m.name || `trail-${new Date().toISOString()}`;
  trail.description = m.description || undefined;
  trail.date = m.date || undefined;
  trail.duration = m.duration;
  trail.elevation_gain = m.elevation_gain;
  trail.elevation_loss = m.elevation_loss;
  trail.distance = m.distance;

  if (m.point_count > 0) {
    trail.lat = m.lat;
    trail.lon = m.lon;
    trail.min_lat = m.min_lat;
    trail.max_lat = m.max_lat;
    trail.min_lon = m.min_lon;
    trail.max_lon = m.max_lon;
  }

  for (const wpt of m.waypoints ?? []) {
    const waypoint = new Waypoint(wpt.lat, wpt.lon);
    waypoint.id = cryptoRandomString({ length: 15 });
    waypoint.name = wpt.name ?? "";
    waypoint.description = wpt.description || undefined;
    if (icons.includes(wpt.icon as (typeof icons)[number])) {
      waypoint.icon = wpt.icon as (typeof icons)[number];
    }
    trail.expand!.waypoints_via_trail!.push(waypoint);
  }

  return trail;
}
