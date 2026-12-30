import 'package:flutter_test/flutter_test.dart';
import 'package:geobase/geobase.dart' show Geographic;
import 'package:wanderer/util/route/off_route_detector.dart';

const _metersPerDegree = 111195.0;

/// A point [north] and [east] metres from a fixed origin on the equator,
/// where a degree is the same length both ways.
Geographic _at(double north, double east) =>
    Geographic(lat: north / _metersPerDegree, lon: east / _metersPerDegree);

/// Points every 10 m along the line through [corners].
List<Geographic> _trail(List<(double, double)> corners) {
  final points = <Geographic>[_at(corners.first.$1, corners.first.$2)];
  for (var i = 1; i < corners.length; i++) {
    final (n0, e0) = corners[i - 1];
    final (n1, e1) = corners[i];
    final steps = (((n1 - n0).abs() + (e1 - e0).abs()) / 10).round();
    for (var s = 1; s <= steps; s++) {
      points.add(_at(n0 + (n1 - n0) * s / steps, e0 + (e1 - e0) * s / steps));
    }
  }
  return points;
}

class _Walker {
  _Walker(List<Geographic> trail) : detector = OffRouteDetector(trail);

  final OffRouteDetector detector;
  var _now = DateTime.utc(2026, 12, 30, 10);

  /// Every state change seen so far.
  final changes = <bool>[];

  void at(
    double north,
    double east, {
    double accuracy = 5,
    int afterSeconds = 5,
  }) {
    _now = _now.add(Duration(seconds: afterSeconds));
    final before = detector.isOffRoute;
    detector.addPosition(_at(north, east), accuracy: accuracy, at: _now);
    if (detector.isOffRoute != before) changes.add(detector.isOffRoute);
  }

  /// Straight on, one position every 7 m.
  void walk((double, double) from, (double, double) to, {double accuracy = 5}) {
    final (n0, e0) = from;
    final (n1, e1) = to;
    final steps = (((n1 - n0).abs() + (e1 - e0).abs()) / 7).ceil();
    for (var s = 0; s <= steps; s++) {
      at(
        n0 + (n1 - n0) * s / steps,
        e0 + (e1 - e0) * s / steps,
        accuracy: accuracy,
      );
    }
  }
}

void main() {
  test('following the trail is never off-route', () {
    final w = _Walker(_trail([(0, 0), (1000, 0), (1000, 1000)]))
      ..walk((0, 0), (1000, 0))
      ..walk((1000, 0), (1000, 1000));
    expect(w.changes, isEmpty);
  });

  test('walking 25 m beside the trail is not off-route', () {
    final w = _Walker(_trail([(0, 0), (1000, 0)]))..walk((0, 25), (1000, 25));
    expect(w.changes, isEmpty);
  });

  test('a single bad position is ignored', () {
    final w = _Walker(_trail([(0, 0), (1000, 0)]))
      ..walk((0, 0), (300, 0))
      ..at(300, 400)
      ..walk((300, 0), (600, 0));
    expect(w.changes, isEmpty);
  });

  test('several bad positions within a few seconds are ignored', () {
    final w = _Walker(_trail([(0, 0), (1000, 0)]))..walk((0, 0), (300, 0));
    for (var i = 0; i < 6; i++) {
      w.at(300, 400, afterSeconds: 1);
    }
    w.at(305, 0);
    expect(w.changes, isEmpty);
  });

  test('leaving and coming back are each reported once', () {
    final w = _Walker(_trail([(0, 0), (1000, 0)]))
      ..walk((0, 0), (300, 0))
      ..walk((300, 0), (300, 200));
    expect(w.changes, [true]);
    expect(w.detector.distanceMeters, closeTo(200, 1));

    w
      ..walk((300, 200), (300, 0))
      ..walk((300, 0), (600, 0));
    expect(w.changes, [true, false]);
  });

  test('one position on the trail does not end being off-route', () {
    final w = _Walker(_trail([(0, 0), (1000, 0)]))
      ..walk((0, 0), (300, 0))
      ..walk((300, 0), (300, 200))
      ..at(300, 0)
      ..at(300, 205);
    expect(w.changes, [true]);
  });

  test('walking along the limit does not flip back and forth', () {
    final w = _Walker(_trail([(0, 0), (2000, 0)]))..walk((0, 0), (300, 0));
    for (var n = 300; n < 1500; n += 7) {
      w.at(n.toDouble(), n.isEven ? 48 : 38);
    }
    expect(w.changes.length, lessThanOrEqualTo(1));
  });

  test('an uncertain position needs a greater distance', () {
    final trail = _trail([(0, 0), (1000, 0)]);
    final uncertain = _Walker(trail)
      ..walk((0, 0), (300, 0))
      ..walk((300, 60), (600, 60), accuracy: 30);
    expect(uncertain.changes, isEmpty);

    final certain = _Walker(trail)
      ..walk((0, 0), (300, 0))
      ..walk((300, 60), (600, 60));
    expect(certain.changes, [true]);
  });

  test('positions of very poor accuracy are ignored', () {
    final w = _Walker(_trail([(0, 0), (1000, 0)]))
      ..walk((0, 0), (300, 0))
      ..walk((300, 400), (600, 400), accuracy: 80);
    expect(w.changes, isEmpty);
  });

  test('a shortcut to a later section is not off-route', () {
    // A loop whose two long sides are 70 m apart.
    final w = _Walker(_trail([(0, 0), (1000, 0), (1000, 70), (0, 70)]))
      ..walk((0, 0), (200, 0))
      ..walk((200, 0), (200, 70))
      ..walk((200, 70), (0, 70));
    expect(w.changes, isEmpty);
  });

  test('a hairpin is followed without a report', () {
    final w = _Walker(_trail([(0, 0), (300, 0), (300, 15), (0, 15)]))
      ..walk((0, 0), (300, 0))
      ..walk((300, 0), (300, 15))
      ..walk((300, 15), (0, 15));
    expect(w.changes, isEmpty);
  });

  test('an out-and-back trail is followed, and left on the way back', () {
    final w = _Walker(_trail([(0, 0), (500, 0), (0, 0)]))
      ..walk((0, 0), (500, 0))
      ..walk((500, 0), (250, 0));
    expect(w.changes, isEmpty);
    w.walk((250, 0), (250, 200));
    expect(w.changes, [true]);
  });

  test('the way to the trailhead is not off-route', () {
    final w = _Walker(_trail([(0, 0), (1000, 0)]))
      ..walk((0, 2000), (0, 0))
      ..walk((0, 0), (300, 0));
    expect(w.changes, isEmpty);
    w.walk((300, 0), (300, 200));
    expect(w.changes, [true]);
  });

  test('joining the trail halfway works', () {
    final w = _Walker(_trail([(0, 0), (5000, 0)]))
      ..walk((4000, 500), (4000, 0))
      ..walk((4000, 0), (4300, 0))
      ..walk((4300, 0), (4300, 200));
    expect(w.changes, [true]);
  });

  test('a trail of two far apart points is measured along the line', () {
    final w = _Walker([_at(0, 0), _at(5000, 0)])..walk((0, 0), (2500, 0));
    expect(w.changes, isEmpty);
  });
}
