import type { BBox, FeatureCollection, LineString } from "geojson";

export type TrackElevation = "file" | "dem" | "none";

export interface TrackProperties {
  name?: string;
  desc?: string;
  type?: string;
  number?: number;
  featureId: number;
  segmentId: number;
  coordinateProperties: { times: (string | null)[] };
  anchors: number[];
  bounding_box_diagonal?: number;
}

export type TrackCollection = FeatureCollection<LineString, TrackProperties> & {
  bbox: BBox;
  wanderer: { v: number; elevation: TrackElevation };
};

/** What a display view draws: the stored track, or the GPX text when there is no readable track. */
export type DisplayRoute = { track?: TrackCollection; gpx_data?: string };

/**
 * The expand with `route` as what is drawn. An empty route, as a failed read gives, keeps the
 * expand as it is. Otherwise a parsed `gpx` is cleared too, because the map draws a track or a
 * parsed gpx before gpx_data.
 */
export function withDisplayRoute<E extends { track?: TrackCollection; gpx_data?: string; gpx?: unknown }>(
  expand: E | undefined,
  route: DisplayRoute,
): E | undefined {
  if (!route.track && !route.gpx_data) {
    return expand;
  }
  return { ...expand, track: route.track, gpx_data: route.gpx_data, gpx: undefined } as E;
}

// Same cap as db/gpx MaxGeoJSONBytes, the track field size and the app. It
// guards against a decompression bomb.
export const MAX_TRACK_BYTES = 64 * 1024 * 1024;

const TRACK_ELEVATIONS: ReadonlyArray<string> = ["file", "dem", "none"];

function isTrackCollection(value: unknown): value is TrackCollection {
  if (typeof value !== "object" || value === null) {
    return false;
  }
  const candidate = value as { type?: unknown; features?: unknown; wanderer?: { v?: unknown; elevation?: unknown } | null };
  return (
    candidate.type === "FeatureCollection" &&
    Array.isArray(candidate.features) &&
    typeof candidate.wanderer === "object" &&
    candidate.wanderer !== null &&
    typeof candidate.wanderer.v === "number" &&
    typeof candidate.wanderer.elevation === "string" &&
    TRACK_ELEVATIONS.includes(candidate.wanderer.elevation)
  );
}

/**
 * Decodes the gzipped GeoJSON track the server stores. Rejects a response that
 * is not ok, a browser without DecompressionStream (no inflate fallback), a body
 * whose compressed or gunzipped size passes `cap`, a truncated or non-gzip body
 * and anything that is not a wanderer track FeatureCollection.
 */
export async function readTrack(response: Response, cap: number = MAX_TRACK_BYTES): Promise<TrackCollection> {
  if (!response.ok) {
    throw new Error(`track request failed with status ${response.status}`);
  }
  if (typeof DecompressionStream === "undefined") {
    throw new Error("this browser cannot decompress the track");
  }

  // Reading the compressed body as a whole lets SvelteKit inline the bytes of a
  // server-side fetch in load, so hydration does not request the track again.
  const compressed = await response.arrayBuffer();
  if (compressed.byteLength > cap) {
    throw new Error("track body is larger than the cap");
  }

  let total = 0;
  const counter = new TransformStream<Uint8Array, Uint8Array>({
    transform(chunk, controller) {
      total += chunk.byteLength;
      if (total > cap) {
        controller.error(new Error("track is larger than the cap once decompressed"));
        return;
      }
      controller.enqueue(chunk);
    },
  });
  const stream = new Blob([compressed]).stream().pipeThrough(new DecompressionStream("gzip")).pipeThrough(counter);
  const text = await new Response(stream).text();

  const parsed: unknown = JSON.parse(text);
  if (!isTrackCollection(parsed)) {
    throw new Error("body is not a wanderer track");
  }
  return parsed;
}

/** False only for a track the server marked as carrying no elevation; a GPX-derived collection shows its chart. */
export function trackShowsElevation(track: FeatureCollection): boolean {
  const marker = (track as { wanderer?: { elevation?: string } }).wanderer?.elevation;
  return marker !== "none";
}

/** The first position of the first LineString feature. */
export function trackStart(track: FeatureCollection): { lat: number; lon: number } | undefined {
  for (const feature of track.features) {
    if (feature.geometry?.type === "LineString") {
      const first = feature.geometry.coordinates[0];
      if (first) {
        return { lat: first[1], lon: first[0] };
      }
    }
  }
  return undefined;
}

/**
 * The time of the first point of the first segment, the instant the server takes a
 * trail's date from. Undefined when that point has no time.
 */
export function trackStartTime(track: TrackCollection): Date | undefined {
  const first = track.features.find((f) => f.geometry?.type === "LineString" && f.geometry.coordinates.length > 0);
  const time = first?.properties?.coordinateProperties?.times?.[0];
  if (!time) {
    return undefined;
  }
  const start = new Date(time);
  return Number.isNaN(start.getTime()) ? undefined : start;
}

/**
 * The start time to show next to a record's date: the track's start, but only while
 * the date is still the UTC day the track started on. A date the user changed keeps
 * no time, since the track's time would no longer belong to it.
 */
export function startTimeForDate(date: string | undefined, track: TrackCollection | undefined): Date | undefined {
  if (!date || !track) {
    return undefined;
  }
  const start = trackStartTime(track);
  return start && start.toISOString().slice(0, 10) === date.slice(0, 10) ? start : undefined;
}
