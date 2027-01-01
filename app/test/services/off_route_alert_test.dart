import 'package:flutter_test/flutter_test.dart';
import 'package:geobase/geobase.dart' show Geographic;
import 'package:wanderer/services/off_route_alert.dart';

void main() {
  late List<String> calls;
  late bool enabled;
  late OffRouteAlert alert;
  late DateTime now;

  setUp(() {
    calls = [];
    enabled = true;
    now = DateTime.utc(2026, 12, 30, 10);
    alert = OffRouteAlert(
      trail: const [Geographic(lat: 0, lon: 0), Geographic(lat: 0.01, lon: 0)],
      isEnabled: () => enabled,
      onLeft: (meters) => calls.add('left ${meters.round()}'),
      onReturned: () => calls.add('returned'),
    );
  });

  /// Several positions [metres] beside the trail, 20 seconds in all.
  void beside(double metres, {bool paused = false}) {
    for (var i = 0; i < 5; i++) {
      now = now.add(const Duration(seconds: 4));
      alert.onPosition(
        Geographic(lat: 0.005, lon: metres / 111195),
        accuracy: 5,
        paused: paused,
        at: now,
      );
    }
  }

  test('alerts once per departure and clears on return', () {
    beside(0);
    beside(100);
    beside(150);
    expect(calls, ['left 100']);
    expect(alert.distanceMeters.value, closeTo(150, 1));

    beside(0);
    expect(calls, ['left 100', 'returned']);
    expect(alert.distanceMeters.value, isNull);

    beside(120);
    expect(calls, ['left 100', 'returned', 'left 120']);
  });

  test('knows whether the user is on the trail with the alert switched off', () {
    enabled = false;
    beside(100);
    expect(alert.isOnTrail, isFalse, reason: 'still on the way to it');
    beside(0);
    expect(alert.isOnTrail, isTrue);
    beside(100);
    expect(alert.isOnTrail, isFalse);
    expect(calls, isEmpty);
  });

  test('does not alert while paused, but once resumed off the trail', () {
    beside(0);
    beside(100, paused: true);
    expect(calls, isEmpty);
    beside(100);
    expect(calls, ['left 100']);
  });

  test('positions from before a pause do not count towards an alert', () {
    beside(0);
    void one({required bool paused}) {
      now = now.add(const Duration(seconds: 20));
      alert.onPosition(
        const Geographic(lat: 0.005, lon: 100 / 111195),
        accuracy: 5,
        paused: paused,
        at: now,
      );
    }

    one(paused: false);
    one(paused: false);
    one(paused: true);
    one(paused: false);
    expect(calls, isEmpty);
  });

  test('stays silent when switched off', () {
    enabled = false;
    beside(0);
    beside(100);
    expect(alert.distanceMeters.value, isNull);
    beside(0);
    expect(calls, isEmpty);

    enabled = true;
    beside(100);
    expect(calls, ['left 100']);
  });

  test('walking away after arriving does not alert', () {
    beside(0);
    alert.stop();
    beside(500);
    expect(calls, isEmpty);
  });

  test('arriving clears an active alert', () {
    beside(0);
    beside(100);
    alert.stop();
    expect(calls, ['left 100', 'returned']);
    expect(alert.distanceMeters.value, isNull);
  });
}
