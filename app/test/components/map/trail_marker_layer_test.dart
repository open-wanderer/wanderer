import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/map/map_marker_gestures.dart';
import 'package:wanderer/components/map/trail_layer.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/waypoint.dart';

import 'map_test_harness.dart';

/// Waypoints that are not uploaded yet all have the id `''`, so the layer has
/// to tell them apart by [Waypoint.listKey].
void main() {
  final now = DateTime.utc(2026);
  Waypoint waypoint(String key, double lon) => Waypoint(
    id: '',
    localKey: key,
    lat: 0,
    lon: lon,
    created: now,
    updated: now,
  );

  testWidgets('selects and taps only the one waypoint without a server id', (
    tester,
  ) async {
    final waypoints = [waypoint('local-1-0', -1), waypoint('local-2-0', 1)];
    final tapped = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: MapHost(
          controller: FakeMapController(),
          camera: ml.MapCamera(
            center: const ml.Geographic(lat: 0, lon: 0),
            zoom: 6,
            pitch: 0,
            bearing: 0,
          ),
          child: TrailMarkerLayer(
            trail: Trail(
              id: '',
              name: '',
              created: now,
              updated: now,
              expand: TrailExpand(waypointsViaTrail: waypoints),
            ),
            selectedWaypoint: waypoints.last,
            onWaypointTap: (wp) => tapped.add(wp.listKey),
          ),
        ),
      ),
    );

    final scales = tester
        .widgetList<AnimatedScale>(find.byType(AnimatedScale))
        .map((s) => s.scale);
    expect(scales, [0.875, 1.0]);

    await tester.tap(find.byType(MapMarkerGestures).first);
    expect(tapped, ['local-1-0']);
  });
}
