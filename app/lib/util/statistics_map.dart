import 'package:maplibre/maplibre.dart';
import 'package:wanderer/models/statistics_activity.dart';
import 'package:wanderer/util/geo/polyline.dart';
import 'package:wanderer/util/map/library_clusters.dart';

/// The routes of [activities] by trail id. Trails without a usable route are
/// left out.
Map<String, List<Geographic>> decodeRoutes(
  List<StatisticsActivity> activities,
) {
  final routes = <String, List<Geographic>>{};
  final seen = <String>{};
  for (final a in activities) {
    final id = a.trail?.id;
    final polyline = a.polyline;
    if (id == null || polyline == null || !seen.add(id)) continue;
    try {
      final points = PolylineUtil.decode(polyline);
      if (points.length > 1) routes[id] = points;
    } on RangeError {
      // A polyline that was cut off.
    }
  }
  return routes;
}

/// What the statistics map draws for [activities].
class StatisticsMapData {
  final List<StatisticsActivity> activities;

  /// See [decodeRoutes].
  final Map<String, List<Geographic>> routes;

  /// One line for every trail.
  late final List<Feature<LineString>> trailLines;

  /// One line for every activity, so a trail done twice is in it twice.
  late final List<Feature<LineString>> activityLines;

  /// Every activity that has a route, at the start of it.
  late final ClusterIndex<StatisticsActivity> index;

  /// How many activities have no route to draw.
  late final int withoutRoute;

  StatisticsMapData(this.activities, this.routes) {
    final mapped = [
      for (final a in activities)
        if (_routeOf(a) != null) a,
    ];
    final lines = {
      for (final a in mapped)
        a.trail!.id: Feature(geometry: LineString.from(_routeOf(a)!)),
    };
    trailLines = [...lines.values];
    activityLines = [for (final a in mapped) lines[a.trail!.id]!];
    withoutRoute = activities.length - mapped.length;
    index = ClusterIndex(
      mapped,
      idOf: (a) => a.trail!.id,
      latOf: (a) => _routeOf(a)!.first.lat,
      lonOf: (a) => _routeOf(a)!.first.lon,
    );
  }

  List<Geographic>? _routeOf(StatisticsActivity a) => routes[a.trail?.id];

  /// The area of all routes, null without any.
  LngLatBounds? get bounds => boundsOf(activities);

  /// The area to open on: the region with more than half of the activities, so
  /// that one holiday far away does not zoom the map out. Without such a region
  /// it is the area of all routes.
  LngLatBounds? get openingArea {
    final region = index.largestGroup(_regionZoom);
    final mapped = activities.length - withoutRoute;
    return region.length * 2 > mapped ? boundsOf(region) : bounds;
  }

  /// Activities that are one circle at this zoom, within roughly 50 km, are in
  /// one region.
  static const _regionZoom = 6;

  /// The area of the routes of [activities], null without any.
  LngLatBounds? boundsOf(List<StatisticsActivity> activities) {
    final points = [
      for (final id in {for (final a in activities) a.trail?.id})
        ...?routes[id],
    ];
    return points.isEmpty ? null : LngLatBounds.fromPoints(points);
  }
}
