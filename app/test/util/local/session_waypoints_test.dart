import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/util/local/session_waypoints.dart';

Waypoint _waypoint(String key, {List<String> photos = const []}) => Waypoint(
  id: '',
  localKey: key,
  lat: 47.5,
  lon: 11.25,
  distanceFromStart: 1200,
  icon: FontAwesomeIcons.camera,
  localPhotos: photos,
  created: DateTime.utc(2026, 5, 1, 10),
  updated: DateTime.utc(2026, 5, 1, 10),
);

void main() {
  test('a waypoint survives the round trip with its device-local fields', () {
    final restored = decodeSessionWaypoints(
      encodeSessionWaypoints([
        _waypoint('local-1-0', photos: ['/docs/a.jpg']),
        _waypoint('local-2-0'),
      ]),
    );

    expect(restored.map((w) => w.listKey), ['local-1-0', 'local-2-0']);
    expect(restored.first.localPhotos, ['/docs/a.jpg']);
    expect(restored.first.lat, 47.5);
    expect(restored.first.lon, 11.25);
    expect(restored.first.distanceFromStart, 1200);
    expect(restored.first.icon, FontAwesomeIcons.camera);
    expect(restored.first.id, isEmpty);
  });

  test('nothing stored, or nothing readable, gives no waypoints', () {
    expect(decodeSessionWaypoints(null), isEmpty);
    expect(decodeSessionWaypoints(''), isEmpty);
    expect(decodeSessionWaypoints('{'), isEmpty);
    expect(decodeSessionWaypoints('{}'), isEmpty);
  });

  test('an unreadable entry does not take the others with it', () {
    final entries = jsonDecode(encodeSessionWaypoints([_waypoint('local-1-0')]));
    final restored = decodeSessionWaypoints(
      jsonEncode(['broken', {'lat': 1}, ...entries as List]),
    );

    expect(restored.single.localKey, 'local-1-0');
  });
}
