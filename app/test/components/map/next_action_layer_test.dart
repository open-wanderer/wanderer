import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/map/next_action_layer.dart';
import 'package:wanderer/models/navigate_response.dart';

import 'map_test_harness.dart';

const _metersPerDegree = 6371008.8 * math.pi / 180;

/// 60 m south, then 25 m east: the turn at index 12 is a left turn.
NavigateResponse _response() => NavigateResponse(
  shape: [
    for (var i = 0; i <= 12; i++) [-5.0 * i / _metersPerDegree, 0.0],
    for (var j = 1; j <= 5; j++)
      [-60 / _metersPerDegree, 5.0 * j / _metersPerDegree],
  ],
  maneuvers: const [
    NavigateManeuver(
      instruction: 'Start',
      length: 0,
      beginShapeIndex: 0,
      type: 1,
    ),
    NavigateManeuver(
      instruction: 'Turn left',
      length: 0,
      beginShapeIndex: 12,
      type: 15,
    ),
    NavigateManeuver(
      instruction: 'Arrive',
      length: 0,
      beginShapeIndex: 17,
      type: 4,
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester, {
  required int index,
  double mapBearing = 0,
  NavigateResponse? response,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: MapHost(
        controller: FakeMapController(),
        camera: ml.MapCamera(
          center: const ml.Geographic(lon: 0, lat: 0),
          zoom: 10,
          bearing: mapBearing,
          pitch: 0,
        ),
        child: NextActionLayer(response: response ?? _response(), index: index),
      ),
    ),
  );
}

/// Clockwise rotation, in degrees, with which the icon appears on screen.
double _onScreenRotation(WidgetTester tester) {
  final m = tester.renderObject(find.byType(Icon)).getTransformTo(null);
  final degrees = math.atan2(m.storage[1], m.storage[0]) * 180 / math.pi;
  return (degrees % 360 + 360) % 360;
}

void expectRotation(WidgetTester tester, double expected) {
  final actual = _onScreenRotation(tester);
  final d = (actual - expected).abs() % 360;
  expect(d > 180 ? 360 - d : d, lessThan(2), reason: 'rotation $actual');
}

void main() {
  testWidgets('a left turn after walking south is rotated half a turn', (
    tester,
  ) async {
    await _pump(tester, index: 1);
    expect(tester.widget<Icon>(find.byType(Icon)).icon, Icons.turn_left);
    expectRotation(tester, 180);
  });

  testWidgets('it turns with the map', (tester) async {
    await _pump(tester, index: 1, mapBearing: 180);
    expectRotation(tester, 0);

    await _pump(tester, index: 1, mapBearing: 90);
    expectRotation(tester, 90);
  });

  testWidgets('the destination flag stays upright', (tester) async {
    await _pump(tester, index: 2);
    expect(tester.widget<Icon>(find.byType(Icon)).icon, Icons.flag);
    expectRotation(tester, 0);

    await _pump(tester, index: 2, mapBearing: 90);
    expectRotation(tester, 0);
  });

  testWidgets('a new index moves to the new icon, one at a time', (
    tester,
  ) async {
    await _pump(tester, index: 1);
    expect(find.byType(Icon), findsOneWidget);

    await _pump(tester, index: 2);
    expect(find.byType(Icon), findsOneWidget);
    expect(tester.widget<Icon>(find.byType(Icon)).icon, Icons.flag);
  });
}
