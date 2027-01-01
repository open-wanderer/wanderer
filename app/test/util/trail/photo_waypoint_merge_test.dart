import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/util/trail/photo_waypoint_merge.dart';

/// The time and distance cases mirror `db/routes/waypoint_cluster_test.go`.
void main() {
  DateTime minutes(int m) => DateTime.utc(2026).add(Duration(minutes: m));

  /// Takes the photos in order, each as (latitude, minutes).
  List<Waypoint> take(
    List<(double, int)> photos, {
    PhotoWaypointMerge merge = const PhotoWaypointMerge(),
  }) {
    final waypoints = <Waypoint>[];
    for (final (i, (lat, minute)) in photos.indexed) {
      final position = ml.Geographic(lat: lat, lon: 11);
      final time = minutes(minute);
      final match = merge.match(waypoints, position: position, time: time);
      if (match == null) {
        waypoints.add(
          Waypoint(
            id: '',
            localKey: 'local-$i-0',
            lat: lat,
            lon: 11,
            distanceFromStart: 100.0 * i,
            icon: photoWaypointIcon(1),
            localPhotos: ['$i.jpg'],
            created: time,
            updated: time,
          ),
        );
      } else {
        waypoints[waypoints.indexOf(match)] = addPhoto(
          match,
          localPhotos: [...match.localPhotos, '$i.jpg'],
          position: position,
          distanceFromStart: 100.0 * i,
          time: time,
        );
      }
    }
    return waypoints;
  }

  test('photos of the same spot on the way out and back stay apart', () {
    expect(take([(47.0, 8), (47.0002, 300)]), hasLength(2));
  });

  test('a chain of photos, each close in time to the last, is one waypoint', () {
    final waypoint = take([(47.0, 0), (47.0001, 10), (47.0, 20)]).single;

    expect(waypoint.localPhotos, ['0.jpg', '1.jpg', '2.jpg']);
    expect(waypoint.lat, closeTo(47.0000333, 1e-7));
    expect(waypoint.distanceFromStart, closeTo(100, 1e-9));
    expect(waypoint.icon, FontAwesomeIcons.images);
    expect(waypoint.localKey, 'local-0-0');
    expect((waypoint.created, waypoint.updated), (minutes(0), minutes(20)));
  });

  test('a photo outside the radius gets a waypoint of its own', () {
    // About 67 m.
    final waypoints = take([(47.0, 0), (47.0006, 1)]);

    expect(waypoints, hasLength(2));
    expect(waypoints.first.icon, FontAwesomeIcons.image);
  });

  test('the category decides whether and how far photos are merged', () {
    final off = PhotoWaypointMerge.fromCategorySettings({
      'wp_merge_enabled': false,
      'wp_merge_radius': 50,
    });
    final wide = PhotoWaypointMerge.fromCategorySettings({
      'wp_merge_radius': 100,
    });

    expect(take([(47.0, 0), (47.0, 1)], merge: off), hasLength(2));
    expect(take([(47.0, 0), (47.0006, 1)], merge: wide), hasLength(1));
  });

  test('missing or unusable settings keep the defaults', () {
    for (final settings in [
      null,
      <String, dynamic>{},
      <String, dynamic>{'wp_merge_enabled': 'no', 'wp_merge_radius': -1},
    ]) {
      final merge = PhotoWaypointMerge.fromCategorySettings(settings);
      expect(merge.enabled, isTrue);
      expect(merge.radiusMeters, 50);
    }
  });

  test('a full waypoint takes no more photos', () {
    final photos = List.filled(PhotoWaypointMerge.maxPhotos + 1, (47.0, 0));

    expect(take(photos).map((w) => w.localPhotos.length), [99, 1]);
  });
}
