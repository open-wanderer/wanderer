import 'package:gpx/gpx.dart';
import 'package:maplibre/maplibre.dart' show Geographic, SphericalGreatCircle;
import 'package:wanderer/util/gpx/conversion.dart' show plannedRouteYear;

/// The instant a planned route's point times count from.
final plannedRouteStart = DateTime.utc(plannedRouteYear);

/// The track points of one planned leg, with [seconds] spread over them by
/// distance from [start].
///
/// Drops the closing point of every leg but the last: it is the next leg's
/// opening point. A degenerate 1-point leg keeps its single point rather than
/// emitting an empty trkseg, which `anchorsFromTrack` would skip and so lose
/// that anchor.
///
/// Every reader measures a leg from its first to its last own point, so the last
/// emitted point carries the full [seconds]; the hop to the next anchor counts
/// for neither leg. A straight leg would be left with one point and lose its
/// duration, so it gets a second one just before the anchor.
List<Wpt> timedLegPoints({
  required List<Geographic> points,
  required List<double>? elevations,
  required DateTime start,
  required double seconds,
  required bool isLast,
}) {
  double? eleAt(int i) => i < (elevations?.length ?? 0) ? elevations![i] : null;

  final leg = [
    for (var i = 0; i < points.length; i++)
      Wpt(lat: points[i].lat, lon: points[i].lon, ele: eleAt(i)),
  ];
  if (!isLast && leg.length > 1) {
    final end = leg.removeLast();
    if (leg.length == 1 && seconds > 0) {
      leg.add(_justBefore(end, from: leg.first));
    }
  }

  final distances = [0.0];
  for (var i = 1; i < leg.length; i++) {
    distances.add(
      distances.last +
          SphericalGreatCircle(
            Geographic(lat: leg[i - 1].lat!, lon: leg[i - 1].lon!),
          ).distanceTo(Geographic(lat: leg[i].lat!, lon: leg[i].lon!)),
    );
  }
  final total = distances.last;
  for (var i = 0; i < leg.length; i++) {
    final share = i == 0
        ? 0.0
        : i == leg.length - 1 || total <= 0
        ? 1.0
        : distances[i] / total;
    leg[i].time = start.add(
      Duration(milliseconds: (seconds * 1000 * share).round()),
    );
  }
  return leg;
}

/// The point 99% of the way along the straight line to [end], the short way
/// round the 180th meridian.
Wpt _justBefore(Wpt end, {required Wpt from}) {
  const share = 0.99;
  final dLon = (end.lon! - from.lon! + 540) % 360 - 180;
  final startEle = from.ele;
  final endEle = end.ele;
  return Wpt(
    lat: from.lat! + (end.lat! - from.lat!) * share,
    lon: (from.lon! + dLon * share + 540) % 360 - 180,
    ele: startEle == null || endEle == null
        ? null
        : startEle + (endEle - startEle) * share,
  );
}
