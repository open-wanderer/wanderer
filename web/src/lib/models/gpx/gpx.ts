import * as xml2js from 'isomorphic-xml2js';
import { parseGpxXml } from './parse-xml';
import Metadata from './metadata';
import Person from './person';
import Route from './route';
import Track from './track';
import TrackSegment, { segmentDurationMs } from './track-segment';
import { allDatesToISOString, haversineDistance, removeEmpty } from './utils';
import Waypoint, { hasUsablePosition } from './waypoint';
import GpxMetricsComputation from './gpx-metrics-computation';
import { encodePolyline } from '#lib/util/polyline_util.ts';
import { APIError } from '#lib/util/api_util.ts';
import type { ValhallaHeightResponse } from '../valhalla';
import { bbox } from '#lib/util/geojson_util.ts';

function trackHasPositions(track: Track): boolean {
  return track.trkseg?.some(segment => segment.trkpt?.some(hasUsablePosition)) ?? false;
}

function routeHasPositions(route: Route): boolean {
  return route.rtept?.some(hasUsablePosition) ?? false;
}

const defaultAttributes = {
  version: '1.1',
  creator: 'wanderer',
  xmlns: 'http://www.topografix.com/GPX/1/1',
  'xmlns:xsi': 'http://www.w3.org/2001/XMLSchema-instance',
  'xsi:schemaLocation':
    'http://www.topografix.com/GPX/1/1 http://www.topografix.com/GPX/1/1/gpx.xsd'
}


type GPXFeature = {
  centroid: { lat: number; lon: number };
  boundingBox: { minLat: number; maxLat: number; minLon: number; maxLon: number };
  distance: number;
  cumulativeDistance: number[]
  elevationGain?: number;
  elevationLoss?: number;
  duration: number;
  hash?: string;
};

export default class GPX {
  $: {
    version: string;
    creator: string;
    xmlns: string;
    'xmlns:xsi': string;
    'xsi:schemaLocation': string;
  }
  extensions?: string;
  metadata?: Metadata;
  wpt?: Waypoint[];
  rte?: Route[];
  trk?: Track[];
  private _features?: GPXFeature;

  get features(): GPXFeature {
    if (!this._features) {
      this._features = this.getTotals();
    }
    return this._features;
  }

  set features(value: GPXFeature | undefined) {
    this._features = value;
  }

  constructor(object: {
    $?: {
      version: string,
      creator: string,
      xmlns: string,
      'xmlns:xsi': string,
      'xsi:schemaLocation': string,
    }
    extensions?: string,
    metadata?: Metadata,
    wpt?: Waypoint[] | Waypoint,
    rte?: Route[] | Route,
    trk?: Track[],
  }) {
    this.$ = Object.assign({}, defaultAttributes, object.$ || {});
    if (object.extensions) {
      this.extensions = object.extensions;
    }

    if (object.metadata) {
      this.metadata = object.metadata;
      // Files can carry the plain-text <email> form, which GPX 1.1 does not allow.
      const author = this.metadata.author;
      if (author && typeof author === 'object') {
        this.metadata.author = new Person(author);
      }
    }
    if (object.wpt) {
      if (!Array.isArray(object.wpt)) {
        object.wpt = [object.wpt];
      }
      this.wpt = object.wpt.filter(trk => typeof trk === 'object').map(wpt => new Waypoint(wpt))
    }
    // A childless <rte> or <trk> parses to a string and is kept as an empty route or track.
    if (object.rte != null) {
      if (!Array.isArray(object.rte)) {
        object.rte = [object.rte];
      }
      this.rte = object.rte.map(rte => new Route(rte && typeof rte === 'object' ? rte : {} as Route))
    }
    if (object.trk != null) {
      if (!Array.isArray(object.trk)) {
        object.trk = [object.trk];
      }
      this.trk = object.trk.map(trk => new Track(trk && typeof trk === 'object' ? trk : {} as Track))
    }

    removeEmpty(this);
  }

  getTotals(): GPXFeature {
    let totalElevationGain = 0;
    let totalElevationLoss = 0;
    let totalDuration = 0;
    let totalDistance = 0;
    let totalLat = 0
    let totalLon = 0
    let summedPointCount = 0

    const metrics = new GpxMetricsComputation(5, 5);

    let minLat = Infinity, maxLat = -Infinity, minLon = Infinity, maxLon = -Infinity;

    for (const track of this.trk ?? []) {
      for (const segment of track.trkseg ?? []) {
        const points = segment.trkpt ?? [];

        totalDuration += segmentDurationMs(segment);

        const pointLength = points.length
        for (let i = 0; i < pointLength; i++) {
          const point = points[i];
          metrics.addAndFilter(point)

          totalLat += point.$.lat ?? 0;
          totalLon += point.$.lon ?? 0;
          summedPointCount++;

          minLat = Math.min(minLat, point.$.lat ?? Infinity);
          maxLat = Math.max(maxLat, point.$.lat ?? -Infinity);
          minLon = Math.min(minLon, point.$.lon ?? Infinity);
          maxLon = Math.max(maxLon, point.$.lon ?? -Infinity);
        }
      }
    }

    // final* rather than total*Smoothed: the track is complete here, so an
    // excursion still pending in the noise filter (a climb the track ends on)
    // is real and must be counted. The total*Smoothed fields deliberately
    // exclude it to stay monotonic for per-segment differencing consumers.
    totalElevationGain = metrics.finalElevationGain;
    totalElevationLoss = metrics.finalElevationLoss;
    totalDistance = metrics.totalDistance;

    const boundingBox = { minLat, maxLat, minLon, maxLon };
    const centroid = { lat: totalLat / summedPointCount, lon: totalLon / summedPointCount };

    return {
      centroid,
      boundingBox,
      distance: totalDistance,
      // Raw (unsmoothed), index-aligned with flatten() — one entry
      // per point, first entry 0 — reserved for position interpolation
      // (the trail-edit crop slider). Since 2026-08-01 this is the same
      // accumulator as the reported `distance` above (both are
      // metrics.totalDistance), so the last entry here equals that total
      // by construction — see the executable invariant in gpx.test.ts.
      cumulativeDistance: metrics.cumulativeDistance,
      elevationGain: totalElevationGain,
      elevationLoss: totalElevationLoss,
      duration: Math.abs(totalDuration)
    }
  }

  /**
   * Converts the routes into tracks when no track has a usable point, so a
   * route-only file, or one whose tracks are empty, is measured from its routes.
   * Totals, the map and GPX export all operate on `<trk>`, so without this such
   * a file imports with zero distance, elevation and duration. Planners such as
   * GaiaGPS export saved routes this way (open-wanderer/wanderer#1356).
   */
  convertRoutesToTracks(): boolean {
    if (this.trk?.some(trackHasPositions) || !this.rte?.some(routeHasPositions)) {
      return false;
    }

    this.trk = this.rte.map(route => {
      const track = new Track({
        name: route.name,
        cmt: route.cmt,
        desc: route.desc,
        src: route.src,
        number: route.number,
        type: route.type,
        extensions: route.extensions,
      });
      const segment = new TrackSegment({});
      segment.trkpt = route.rtept?.filter(hasUsablePosition);
      track.trkseg = [segment];
      return track;
    });

    this.rte = undefined;
    this._features = undefined;
    return true;
  }

  /**
   * The first track with a usable point. Name, start point, date and the
   * editor's anchors come from it, so an empty leading `<trk>` hides nothing.
   */
  firstTrackWithPositions(): Track | undefined {
    return this.trk?.find(trackHasPositions);
  }

  /**
   * Drops the tracks before the first track with a usable point. Editors edit
   * the first track, so an empty leading `<trk>` would leave nothing to edit.
   */
  dropLeadingTracksWithoutPositions(): void {
    const first = this.firstTrackWithPositions();
    if (first && this.trk && this.trk[0] !== first) {
      this.trk = this.trk.slice(this.trk.indexOf(first));
      this._features = undefined;
    }
  }

  /** The first route with a usable point. */
  firstRouteWithPositions(): Route | undefined {
    return this.rte?.find(routeHasPositions);
  }

  /** Whether any track or route point has a position, as the app decides what it can import. */
  hasPositions(): boolean {
    return this.flatten().length > 0 || (this.rte?.some(route => route.rtept?.some(hasUsablePosition)) ?? false);
  }

  flatten() {
    const points: Waypoint[] = [];

    this.trk?.forEach(track => {
      track.trkseg?.forEach(segment => {
        segment.trkpt?.forEach(pt => {
          points.push(pt);
        });
      });
    });

    return points;
  }

  async correctElevation(f: (url: RequestInfo | URL, config?: RequestInit) => Promise<Response> = fetch) {
    let coordinates: number[][] = []
    for (const track of this.trk ?? []) {
      for (const segment of track.trkseg ?? []) {
        if (!segment.trkpt) {
          continue
        }
        coordinates = coordinates.concat(segment.trkpt.map(pt => [pt.$.lat ?? 0, pt.$.lon ?? 0]))
      }
    }

    const shape = encodePolyline(coordinates);
    const r2 = await f("/api/v1/valhalla/height", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ encoded_polyline: shape }) })

    if (!r2.ok) {
      const response = await r2.json();
      throw new APIError(r2.status, response.message, response.detail)
    }

    const heightResponse: ValhallaHeightResponse = await r2.json()
    const heights = heightResponse.height ?? [];

    // Anything else would write `undefined` over the file's own elevations.
    if (heights.length !== coordinates.length || !heights.some((height) => Number.isFinite(height))) {
      return;
    }

    let heightIndex = 0;
    for (const track of this.trk ?? []) {
      for (const segment of track.trkseg ?? []) {
        if (!segment.trkpt) {
          continue
        }
        segment.trkpt.forEach((pt) => {
          pt.ele = heights[heightIndex]
          heightIndex++;
        })
      }
    }
    this.features = this.getTotals()
  }

  static parse(gpxString: string): GPX {
    const xml = parseGpxXml(gpxString);
    if (!xml || !Object.prototype.hasOwnProperty.call(xml, 'gpx')) {
      throw new Error('Missing GPX root element');
    }
    return new GPX({
      $: xml.gpx.$,
      metadata: xml.gpx.metadata,
      wpt: xml.gpx.wpt,
      rte: xml.gpx.rte,
      trk: xml.gpx.trk
    });
  }

  toGeoJSON(includeRoute: boolean = false, includeWaypoints: boolean = false): GeoJSON.FeatureCollection {
    const features: GeoJSON.Feature[] = [];

    if (this.wpt && includeWaypoints) {
      for (const wpt of this.wpt) {
        features.push(wpt.toGeoJSON());
      }
    }

    if (this.rte && includeRoute) {
      for (const rte of this.rte) {
        features.push(rte.toGeoJSON());
      }
    }

    if (this.trk) {
      for (const trk of this.trk) {
        features.push(...trk.toGeoJSON());
      }
    }

    let geojson: GeoJSON.FeatureCollection = {
      type: "FeatureCollection",
      features
    };
    
    geojson.bbox = bbox(geojson)

    return geojson
  }

  toString(options?: xml2js.BuilderOptions) {
    options = options || {};
    options.rootName = 'gpx';

    const builder = new xml2js.Builder(options)
    const gpx = new GPX(this);
    // Deleted, not cleared: the builder writes an element for every own key.
    delete (gpx as any)._features;
    allDatesToISOString(gpx);

    let xmlString = builder.buildObject(gpx);

    // The browser builder creates elements with createElement, so the root is in
    // no namespace and Firefox's XMLSerializer drops the xmlns attribute it was
    // given. Put it back when the serialized root really has none: a file may
    // keep its own namespace (GPX 1.0), and a second xmlns makes the XML invalid.
    // Attribute values may contain an unescaped ">", so skip over quoted values
    // instead of stopping at the first one.
    const rootTag = xmlString.match(/<gpx(?:[^>"']|"[^"]*"|'[^']*')*>/)?.[0] ?? "";
    if (!/\sxmlns=/.test(rootTag)) {
      xmlString = xmlString.replace('<gpx', `<gpx xmlns="${defaultAttributes["xmlns"]}"`);
    }

    // Safari for some ungodly reason adds empty xmlns attributes to every tag...
    xmlString = xmlString.replace(/ xmlns=""/g, '');

    return xmlString;
  }
}
