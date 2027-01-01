import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:geobase/geobase.dart' show Geographic;
import 'package:gpx/gpx.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/route/remaining_distance.dart';

const _metersPerDegree = 111195.0;

Geographic _at((double, double) p) => Geographic(
  lat: 47 + p.$2 / _metersPerDegree,
  lon: 9 + p.$1 / (_metersPerDegree * math.cos(47 * math.pi / 180)),
);

/// 2 km straight north.
(double, double) _straight(double d) => (0, d);

/// A square of 500 m sides that ends where it starts.
(double, double) _square(double d) => switch (d) {
  < 500 => (0, d),
  < 1000 => (d - 500, 500),
  < 1500 => (500, 1500 - d),
  _ => (2000 - d, 0),
};

Gpx _track((double, double) Function(double) path, {double? elevation = 100}) =>
    Gpx()
      ..trks = [
        Trk(
          trksegs: [
            Trkseg(
              trkpts: [
                for (var d = 0.0; d <= 2000; d += 10)
                  Wpt(
                    lat: _at(path(d)).lat,
                    lon: _at(path(d)).lon,
                    ele: elevation,
                  ),
              ],
            ),
          ],
        ),
      ];

/// With a turn every 500 m, the last one being the end.
NavigateResponse _route((double, double) Function(double) path) =>
    NavigateResponse(
      shape: [
        for (var d = 0.0; d <= 2000; d += 10)
          [_at(path(d)).lat, _at(path(d)).lon],
      ],
      maneuvers: [
        for (var i = 0; i <= 4; i++)
          NavigateManeuver(instruction: '', length: 0, beginShapeIndex: i * 50),
      ],
    );

void main() {
  /// Walks the [positions] and returns what is left after the last one, on a
  /// trail said to be [trailMeters] long.
  double? left(
    (double, double) Function(double) path,
    Iterable<(double, double)> positions, {
    double? elevation = 100,
    double? trailMeters = 1900,
    bool arrived = false,
    ({int maneuverIndex, double walkedMeters})? resumed,
  }) {
    final matcher = trackMatcherFor(
      _track(path, elevation: elevation),
      route: _route(path),
      resumed: resumed,
    )!;
    double? along;
    for (final p in positions) {
      along = matcher.update(_at(p), accuracy: 5);
    }
    return remainingTrailMeters(
      alongMeters: along,
      trackMeters: matcher.totalMeters,
      trailMeters: trailMeters,
      arrived: arrived,
    );
  }

  Iterable<(double, double)> walk(
    (double, double) Function(double) path,
    double from,
    double to,
  ) => [for (var d = from; d <= to; d += 10) path(d)];

  test('starts at the length of the trail and ends at 0', () {
    expect(left(_straight, [(0, 0)]), closeTo(1900, 1));
    expect(left(_straight, walk(_straight, 0, 1000)), closeTo(950, 15));
    expect(left(_straight, walk(_straight, 0, 2000)), closeTo(0, 1));
  });

  test('is unknown off the trail, and known again after a shortcut', () {
    final out = [
      ...walk(_straight, 0, 300),
      for (var x = 10.0; x <= 200; x += 10) (x, 300.0),
    ];
    expect(left(_straight, out), isNull);

    final back = [
      ...out,
      for (var y = 310.0; y <= 1500; y += 10) (200.0, y),
      for (var x = 190.0; x >= 0; x -= 10) (x, 1500.0),
    ];
    expect(left(_straight, back), isNull);
    expect(
      left(_straight, [...back, ...walk(_straight, 1510, 1600)]),
      closeTo(380, 15),
    );
  });

  test('is 0 once arrived, wherever the user is', () {
    expect(left(_straight, [(300, 900)], arrived: true), 0);
  });

  test('works on a trail without elevation', () {
    expect(
      left(_straight, walk(_straight, 0, 1000), elevation: null),
      closeTo(950, 15),
    );
  });

  test('uses the length of the track when the trail has none', () {
    for (final meters in [null, 0.0]) {
      expect(left(_straight, [(0, 0)], trailMeters: meters), closeTo(2000, 5));
    }
  });

  test('there is no matcher without a track', () {
    expect(trackMatcherFor(Gpx(), route: _route(_straight)), isNull);
  });

  group('a round trip', () {
    test('starts at its full length', () {
      expect(left(_square, [_square(0)]), closeTo(1900, 1));
    });

    // Its start and its end are the same place.
    test('resumed near its end continues there', () {
      for (final at in [1900.0, 1960.0, 1990.0]) {
        expect(
          left(
            _square,
            [_square(at)],
            resumed: (maneuverIndex: 3, walkedMeters: at),
          ),
          closeTo((2000 - at) * 0.95, 15),
          reason: 'at $at m',
        );
      }
    });

    test('resumed in the middle, or right after the start', () {
      expect(
        left(
          _square,
          [_square(1200)],
          resumed: (maneuverIndex: 2, walkedMeters: 1200),
        ),
        closeTo(760, 15),
      );
      expect(
        left(
          _square,
          [_square(20)],
          resumed: (maneuverIndex: 0, walkedMeters: 20),
        ),
        closeTo(1881, 15),
      );
    });

    // The saved turn can be up to 30 m ahead of the user.
    test('resumed just before a turn', () {
      expect(
        left(
          _square,
          [_square(1475)],
          resumed: (maneuverIndex: 3, walkedMeters: 1475),
        ),
        closeTo(499, 15),
      );
    });
  });

  test('is shown in both units', () {
    final meters = left(_straight, walk(_straight, 0, 1000), trailMeters: 6000);
    expect(formatDistance(meters), matches(r'^(2\.9\d|3\.0\d) km$'));
    expect(formatDistance(meters, unit: 'imperial'), matches(r'^1\.8\d mi$'));
  });
}
