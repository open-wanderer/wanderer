import 'dart:math' as math;

import 'package:geobase/geobase.dart' show Geographic, SphericalGreatCircle;
import 'package:gpx/gpx.dart';
import 'package:wanderer/components/trail/elevation_profile.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/gpx/gpx.dart';
import 'package:wanderer/util/route/track_position_matcher.dart';

/// Finds the user on the track of [gpx], in metres along it. Null when there is
/// no track.
///
/// The metres are those of the elevation chart. The chart leaves out points
/// without elevation; when hardly any point has one, all of them are used, so
/// that the distance to the end is known on these trails too.
///
/// [resumed] is for a session that is continued: the start and the end of a
/// round trip are the same place, so the position alone does not tell them
/// apart.
TrackPositionMatcher? trackMatcherFor(
  Gpx gpx, {
  required NavigateResponse route,
  ({int maneuverIndex, double walkedMeters})? resumed,
}) {
  final withElevation = buildRawTrackPoints(gpx);
  var points = [for (final p in withElevation) p.lonlat];
  var meters = [for (final p in withElevation) p.distanceM];
  if (points.length < 2) {
    points = gpx.allPoints;
    meters = _metersAlong(points);
  }
  if (points.length < 2) return null;

  final length = meters.last;
  final share = resumed == null
      ? 0.0
      : _shareOfRoute(route, resumed.maneuverIndex);
  return TrackPositionMatcher(
    shape: points,
    cumulativeMeters: meters,
    // A little further back, because the route of the directions and the track
    // differ slightly. The first position corrects it.
    initialMeters: share > 0 ? math.max(0, length * share * 0.95 - 50) : null,
    covered:
        resumed != null && (share >= 1 || resumed.walkedMeters >= length / 2),
  );
}

/// How much of the trail is still ahead of the user, or null if unknown.
///
/// [alongMeters] and [trackMeters] are measured along the track. Its length
/// differs a little from [trailMeters], the smoothed length shown for the
/// trail, so the share ahead is applied to the latter.
double? remainingTrailMeters({
  required double? alongMeters,
  required double? trackMeters,
  required double? trailMeters,
  required bool arrived,
}) {
  if (arrived) return 0;
  if (alongMeters == null || trackMeters == null || trackMeters <= 0) {
    return null;
  }
  final length = trailMeters != null && trailMeters > 0
      ? trailMeters
      : trackMeters;
  return length * (1 - alongMeters / trackMeters).clamp(0.0, 1.0);
}

/// How far along [route] the maneuver at [index] is, from 0 to 1.
double _shareOfRoute(NavigateResponse route, int index) {
  final shape = route.shapeAsGeographic;
  if (shape.length < 2 || route.maneuvers.isEmpty) return 0;
  final maneuver = route.maneuvers[index.clamp(0, route.maneuvers.length - 1)];
  final meters = _metersAlong(shape);
  if (meters.last <= 0) return 0;
  return meters[maneuver.beginShapeIndex.clamp(0, shape.length - 1)] /
      meters.last;
}

List<double> _metersAlong(List<Geographic> points) {
  final meters = <double>[];
  for (final (i, point) in points.indexed) {
    meters.add(
      i == 0
          ? 0
          : meters.last + SphericalGreatCircle(points[i - 1]).distanceTo(point),
    );
  }
  return meters;
}
