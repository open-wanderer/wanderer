import type { TrackCollection } from "#lib/util/track_util.ts";
import type { Actor } from "./activitypub/actor";
import type { ViewerBlock } from "./block";
import type { Trail } from "./trail";

class SummitLog {
  id?: string;
  date: string;
  text?: string;
  gpx?: string;
  _gpx?: File | Blob | null;
  photos: string[];
  _photos?: File[];
  distance?: number
  elevation_gain?: number
  elevation_loss?: number
  // Set by the server, as on a trail.
  elevation_dem?: boolean
  file_has_elevation?: boolean
  duration?: number
  author: string;
  trail?: string;
  iri?: string;
  created?: string;
  // The viewer's block on this log's author, set by the server.
  viewer_block?: ViewerBlock | null;

  expand?: {
    gpx_data?: string;
    // The server's track for display. gpx_data holds the GPX text for the
    // editor, and for display when the track can't be read.
    track?: TrackCollection;
    trail?: Trail;
    author?: Actor
  }

  constructor(date: string, params?: { id?: string, text?: string, distance?: number, elevation_loss?: number, elevation_gain?: number, duration?: number, photos?: string[] }) {
    this.date = date;
    this.id = params?.id;
    this.text = params?.text ?? "";
    this.expand = {}
    this.distance = params?.distance
    this.elevation_gain = params?.elevation_gain
    this.elevation_loss = params?.elevation_loss
    this.duration = params?.duration
    this._gpx = null
    this.photos = params?.photos ?? []
    this._photos = [];
    this.author = "000000000000000"
  }
}

interface SummitLogFilter {
  category: string[],
  subcategory?: string[],
  startDate?: string;
  endDate?: string;
  trail?: string;
}

export { SummitLog, type SummitLogFilter };
