import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gpx/gpx.dart';
import 'package:maplibre/maplibre.dart' show Geographic;
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/gpx/gpx.dart';
import 'package:wanderer/util/gpx/replace_elevations.dart';
import 'package:wanderer/util/route/planner_handoff.dart';

/// A track after [applyTrackTransforms]. [gpx] is what the editor draws and
/// measures, [xml] is what the save uploads. They differ only in heights: a
/// terrain preview draws heights fetched for the editor, while the upload
/// keeps the file's own (or none, for a snap) and asks the server for terrain
/// heights with `elevation_source`.
///
/// Both transforms fall back silently when their network call fails, so
/// `followsRoads`/`terrainPreview` can be false even when the caller asked for
/// them.
typedef TransformedTrack = ({
  Gpx gpx,
  String xml,
  bool followsRoads,
  bool terrainPreview,
});

/// Applies "Follow roads" and the terrain height preview to [originalXml], the
/// track the editor started from. The editor re-runs it from that track
/// whenever the user changes either option, so switching both off restores
/// it.
///
/// Snapping runs before the height fetch so the preview matches the final
/// shape. A snap replaces the geometry through [mergeHeightsIntoGpx], keeping
/// only the first/last point time (enough for the GPX-derived duration) and
/// the source document's waypoints and names; its upload has no heights,
/// which the server fills with terrain heights. A preview without a snap
/// uploads [originalXml] untouched, so per-point times, extensions and route
/// anchor marks all survive.
///
/// [costing] is the Valhalla profile the snap matches against.
Future<TransformedTrack> applyTrackTransforms(
  WidgetRef ref, {
  required String originalXml,
  required bool followRoads,
  required bool terrainHeights,
  required String costing,
}) async {
  final source = await compute(parseGpxSafely, originalXml);
  final unchanged = (
    gpx: source,
    xml: originalXml,
    followsRoads: false,
    terrainPreview: false,
  );
  final points = source.allPoints;
  if (points.length < 2 || (!followRoads && !terrainHeights)) {
    return unchanged;
  }

  final shape = [
    for (final point in points) {'lat': point.lat, 'lon': point.lon},
  ];

  if (followRoads) {
    // `fallbackShape` is the full-resolution geometry, never the ≤500-point
    // request hint, so a failed snap can't persist a decimated track.
    final snap = await snapShapeToRoadsResult(
      ref,
      buildNavShape(points),
      costing,
      fallbackShape: shape,
    );
    if (snap.snapped) {
      final heights = terrainHeights
          ? await fetchHeightsForShape(ref, snap.shape)
          : const <num>[];
      final wpts = source.allWaypoints;
      Gpx merge(List<num> heights) => mergeHeightsIntoGpx(
        snap.shape,
        heights,
        startTime: wpts.firstOrNull?.time,
        endTime: wpts.lastOrNull?.time,
        source: source,
      );
      final upload = merge(const []);
      return (
        gpx: heights.isEmpty ? upload : merge(heights),
        xml: await compute(serializeGpxToXml, upload),
        followsRoads: true,
        terrainPreview: heights.isNotEmpty,
      );
    }
  }

  if (!terrainHeights) return unchanged;
  final heights = await fetchHeightsForShape(ref, shape);
  if (heights.isEmpty) return unchanged;
  final previewXml = await compute(replaceTrackElevationsMessage, (
    originalXml,
    heights,
  ));
  return (
    gpx: await compute(parseGpxSafely, previewXml),
    xml: originalXml,
    followsRoads: false,
    terrainPreview: true,
  );
}

/// Measures [track] the way a fresh capture is measured, for
/// [withTransformedTrack]. Runs [trailFromGpx] off the UI thread: the metrics
/// walk every track point.
Future<Trail> measureTrack(TransformedTrack track) {
  // An explicit args record, never a capturing closure.
  return compute(trailFromGpxIsolate, (
    gpx: track.gpx,
    fallbackName: null,
    movingDuration: null,
    gpxData: null,
  ));
}

/// Swaps [track] in as [trail]'s track, taking every value derived from it
/// (distance, elevation, duration, start point, bounds) from [measured], see
/// [measureTrack]. Everything else — name, description, category, waypoints,
/// photos, moving time, the staged elevation source — stays as it is, and so
/// does the kept original, so the transforms can be switched off again.
///
/// Synchronous on purpose: a caller that awaited the measurement applies this
/// to its trail as it is now, so an edit made meanwhile is not lost.
Trail withTransformedTrack(
  Trail trail,
  TransformedTrack track, {
  required Trail measured,
}) {
  return trail.copyWith(
    distance: measured.distance,
    elevationGain: measured.elevationGain,
    elevationLoss: measured.elevationLoss,
    duration: measured.duration,
    lat: measured.lat,
    lon: measured.lon,
    minLat: measured.minLat,
    maxLat: measured.maxLat,
    minLon: measured.minLon,
    maxLon: measured.maxLon,
    trackFollowsRoads: track.followsRoads,
    expand: (trail.expand ?? const TrailExpand()).copyWith(
      gpx: track.gpx,
      gpxData: track.xml,
    ),
  );
}

/// Whether [track], snapped from [source], really follows roads and previews
/// heights if [source] had any. A snap without a preview would show a track
/// without elevation, and the server could not be relied on to fill it.
bool snapKeepsElevation(TransformedTrack track, {required Gpx? source}) =>
    track.followsRoads &&
    (track.terrainPreview ||
        !(source?.allWaypoints.any((p) => p.ele != null) ?? false));

/// Undoes [withTransformedTrack] on a saved trail: the track, the values
/// derived from it, the waypoint distances and the elevation source go back to
/// [saved], everything else edited since stays. The values are copied rather than measured again
/// because the saved ones can differ from what the file yields.
Trail withSavedTrack(Trail trail, {required Trail saved}) {
  final savedWaypoints = {
    for (final wp in saved.expand?.waypointsViaTrail ?? const <Waypoint>[])
      wp.listKey: wp,
  };

  Waypoint restoreDistance(Waypoint wp) {
    final before = savedWaypoints[wp.listKey];
    if (before != null && before.lat == wp.lat && before.lon == wp.lon) {
      return wp.copyWith(distanceFromStart: before.distanceFromStart);
    }
    final distance = saved.expand?.gpx?.distanceFromStartTo(
      Geographic(lat: wp.lat, lon: wp.lon),
    );
    return distance == null ? wp : wp.copyWith(distanceFromStart: distance);
  }

  return trail.copyWith(
    distance: saved.distance,
    elevationGain: saved.elevationGain,
    elevationLoss: saved.elevationLoss,
    duration: saved.duration,
    lat: saved.lat,
    lon: saved.lon,
    minLat: saved.minLat,
    maxLat: saved.maxLat,
    minLon: saved.minLon,
    maxLon: saved.maxLon,
    trackFollowsRoads: false,
    stagedElevationSource: saved.stagedElevationSource,
    expand: (trail.expand ?? const TrailExpand()).copyWith(
      gpx: saved.expand?.gpx,
      gpxData: saved.expand?.gpxData,
      waypointsViaTrail: trail.expand?.waypointsViaTrail
          ?.map(restoreDistance)
          .toList(),
    ),
  );
}
