import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart';
import 'package:wanderer/models/statistics_activity.dart';
import 'package:wanderer/models/feed_item.dart';
import 'package:wanderer/util/geo/polyline.dart';
import 'package:wanderer/util/statistics_map.dart';

/// A short route that starts at the position.
String _route(double lat, double lon) => PolylineUtil.encode([
  Geographic(lat: lat, lon: lon),
  Geographic(lat: lat + 0.01, lon: lon + 0.02),
]);

StatisticsActivity _activity(String id, {String? trailId, String? polyline}) =>
    StatisticsActivity(
      id: id,
      day: DateTime.utc(2026, 5, 1),
      trail: trailId == null
          ? null
          : ListPreviewTrail(
              id: trailId,
              name: '',
              photos: const [],
              thumbnail: 0,
            ),
      polyline: polyline,
      distance: 0,
      elevationGain: 0,
    );

StatisticsMapData _data(List<StatisticsActivity> activities) =>
    StatisticsMapData(activities, decodeRoutes(activities));

void main() {
  final lake = _route(47, 11);
  final hut = _route(47.001, 11.001);
  final island = _route(-33, 151);

  test('draws a trail once, and once more for every activity on it', () {
    final data = _data([
      _activity('1', trailId: 'lake', polyline: lake),
      _activity('2', trailId: 'hut', polyline: hut),
      _activity('3', trailId: 'lake', polyline: lake),
    ]);

    expect(data.trailLines, hasLength(2));
    expect(data.activityLines, hasLength(3));
    expect(data.withoutRoute, 0);
  });

  test('the circles count activities, not trails', () {
    final data = _data([
      _activity('1', trailId: 'lake', polyline: lake),
      _activity('2', trailId: 'hut', polyline: hut),
      _activity('3', trailId: 'lake', polyline: lake),
    ]);
    final features =
        data.index
                .query(west: -180, south: -90, east: 180, north: 90, zoom: 5)
                .featureCollection['features']!
            as List;

    expect((features.single as Map)['properties']['point_count'], 3);
  });

  test('counts the activities without a usable route', () {
    final data = _data([
      _activity('1', trailId: 'lake', polyline: lake),
      _activity('2'),
      _activity('3', trailId: 'none'),
      _activity('4', trailId: 'empty', polyline: ''),
      _activity(
        '5',
        trailId: 'point',
        polyline: PolylineUtil.encode([Geographic(lat: 1, lon: 1)]),
      ),
      _activity('6', trailId: 'cut', polyline: '${lake}_'),
    ]);

    expect(data.withoutRoute, 5);
    expect(data.activityLines, hasLength(1));
  });

  test('opens on the region with more than half of the activities', () {
    final data = _data([
      _activity('1', trailId: 'island', polyline: island),
      _activity('2', trailId: 'lake', polyline: lake),
      _activity('3', trailId: 'hut', polyline: hut),
      _activity('4', trailId: 'island', polyline: island),
      _activity('5', trailId: 'island', polyline: island),
    ]);

    final area = data.openingArea!;
    expect(area.latitudeSouth, closeTo(-33, 0.0001));
    expect(area.latitudeNorth, closeTo(-32.99, 0.0001));
    expect(area.longitudeWest, closeTo(151, 0.0001));
    expect(area.longitudeEast, closeTo(151.02, 0.0001));
  });

  test('opens on all routes when no region has more than half', () {
    final data = _data([
      _activity('1', trailId: 'island', polyline: island),
      _activity('2', trailId: 'lake', polyline: lake),
      _activity('3', trailId: 'lake', polyline: lake),
      _activity('4', trailId: 'north', polyline: _route(60, 11)),
      _activity('5'),
    ]);

    final area = data.openingArea!;
    expect(area.latitudeSouth, closeTo(-33, 0.0001));
    expect(area.latitudeNorth, closeTo(60.01, 0.0001));
  });

  test('the bounds hold every route', () {
    final data = _data([
      _activity('1', trailId: 'island', polyline: island),
      _activity('2', trailId: 'lake', polyline: lake),
    ]);

    expect(data.bounds!.latitudeSouth, closeTo(-33, 0.0001));
    expect(data.bounds!.latitudeNorth, closeTo(47.01, 0.0001));
  });

  test('has no area without a route', () {
    final data = _data([_activity('1')]);

    expect(data.bounds, isNull);
    expect(data.openingArea, isNull);
  });
}
