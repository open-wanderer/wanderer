import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpx/gpx.dart';
import 'package:maplibre/maplibre.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/provider/navigation_provider.dart';

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// [NavigationState.breadcrumb] entries are [Wpt] (carrying ele/time), not
/// [Geographic] — extracts just lat/lon for equality against a plain
/// [Geographic] fix.
Geographic _asGeo(Wpt wpt) => Geographic(lat: wpt.lat!, lon: wpt.lon!);

/// Build a [NavigateResponse] with three maneuvers and a known shape so that
/// the 30 m advancement threshold is deterministic in tests.

NavigateResponse _buildSampleResponse() {
  return NavigateResponse(
    shape: [
      [47.000, 9.000],
      [47.001, 9.000],
      [47.002, 9.000],
      [47.003, 9.000], // index 3 — maneuver 1 target
      [47.004, 9.000],
      [47.005, 9.000],
      [47.006, 9.000], // index 6 — maneuver 2 target
    ],
    maneuvers: const [
      NavigateManeuver(
        instruction: 'Start',
        length: 300.0,
        beginShapeIndex: 0,
        bearing: 0.0,
      ),
      NavigateManeuver(
        instruction: 'Turn right',
        length: 300.0,
        beginShapeIndex: 3,
        bearing: 90.0,
      ),
      NavigateManeuver(
        instruction: 'Arrive',
        length: 0.0,
        beginShapeIndex: 6,
        bearing: 0.0,
      ),
    ],
  );
}

/// A position very close to shape[3] (maneuver 1 target) — within 30 m.
///
/// shape[3] = Geographic(47.003, 9.000). Offset by ~0.0001° lat ≈ 11 m.
const _nearManeuver1 = Geographic(lat: 47.00301, lon: 9.000);

/// A position clearly off-route near the start — large cross-track distance so
/// its along-track projection stays at ~0 m (well short of maneuver 1).
///
/// The route runs north along lon 9.000; this point sits ~760 m east at the
/// start latitude (47.000, 9.010). Under along-track projection it projects
/// onto shape[0], so [currentManeuverIndex] must remain at 0.
const _farFromManeuver1 = Geographic(lat: 47.000, lon: 9.010);

/// A position very close to shape[6] (maneuver 2 begin) — within 30 m.
///
/// shape[6] = Geographic(47.006, 9.000). Offset by ~0.00001° lat ≈ 1 m. Its
/// projected along-track distance is ~667 m, past maneuver 1's ~333 m.
const _nearManeuver2 = Geographic(lat: 47.00601, lon: 9.000);

/// A position projecting to roughly the route midpoint between maneuver 0
/// (~0 m) and maneuver 1 (~333 m) — about ~178 m along-track. It lies on the
/// route between shape[1] and shape[2] and is > 30 m short of maneuver 1.
const _midpointBeforeManeuver1 = Geographic(lat: 47.0016, lon: 9.000);

/// A position exactly on shape[6] (the maneuver 2 vertex). Its along-track
/// projection must equal maneuver 2's cumulative distance (~667 m).
const _exactlyManeuver2 = Geographic(lat: 47.006, lon: 9.000);

/// Builds a tight hairpin route: an "entry" leg climbing north (shape[0..50])
/// then an "exit" leg descending back south only ~15 m away — offset 0.0002°
/// longitude at this latitude — from shape[51..101]. Every entry-leg point
/// has a spatially-close counterpart on the exit leg that sits hundreds of
/// metres away *along the route*, the exact ambiguity a nearest-point
/// projection gets wrong.
NavigateResponse _buildHairpinResponse() {
  const startLat = 47.0000;
  const stepLat = 0.0001; // ~11.1 m
  const entryLon = 9.0000;
  const exitLon = 9.0002; // ~15.2 m east at this latitude

  final shape = <List<double>>[];
  for (var i = 0; i <= 50; i++) {
    shape.add([startLat + stepLat * i, entryLon]);
  }
  for (var i = 50; i >= 0; i--) {
    shape.add([startLat + stepLat * i, exitLon]);
  }

  return NavigateResponse(
    shape: shape,
    maneuvers: const [
      NavigateManeuver(instruction: 'Start', length: 0, beginShapeIndex: 0),
      NavigateManeuver(
        instruction: 'Continue up entry leg',
        length: 0,
        beginShapeIndex: 5,
      ),
      NavigateManeuver(
        instruction: 'Switchback turn',
        length: 0,
        beginShapeIndex: 51,
      ),
      NavigateManeuver(
        instruction: 'Near end of exit leg',
        length: 0,
        beginShapeIndex: 95,
      ),
      NavigateManeuver(instruction: 'Arrive', length: 0, beginShapeIndex: 101),
    ],
  );
}

/// Builds a ~330 m out-and-back spur route: the return leg retraces the
/// outbound leg's exact coordinates (shape[j] == shape[60 - j] for j <= 29),
/// so points before the apex have a spatially-identical twin a couple
/// hundred metres away *along the route* — inside the map-matcher's
/// off-route search. This is the geometry that produced a reported
/// false "route finished" while biking: a burst of wide-cornering fixes
/// (bikes corner wider than the foot-pace recording) pushes cross-track past
/// the off-route threshold right in the danger zone.
NavigateResponse _buildNarrowSpurResponse() {
  const startLat = 47.0000;
  const stepLat = 0.0001; // ~11.1 m
  const lon = 9.0000;

  final outbound = List.generate(31, (i) => [startLat + stepLat * i, lon]);
  final inbound = outbound.reversed.skip(1).toList();
  final shape = [...outbound, ...inbound];

  return NavigateResponse(
    shape: shape,
    maneuvers: const [
      NavigateManeuver(instruction: 'Start', length: 0, beginShapeIndex: 0),
      NavigateManeuver(
        instruction: 'Approach turnaround',
        length: 0,
        beginShapeIndex: 25,
      ),
      NavigateManeuver(
        instruction: 'On the return leg (false-jump target)',
        length: 0,
        beginShapeIndex: 40,
      ),
      NavigateManeuver(instruction: 'Arrive', length: 0, beginShapeIndex: 60),
    ],
  );
}

/// A place [offset] metres east and north of the trailhead.
Geographic _place((double, double) offset) {
  const metersPerDegree = 111195.0;
  return Geographic(
    lat: 47 + offset.$2 / metersPerDegree,
    lon: 9 + offset.$1 / (metersPerDegree * math.cos(47 * math.pi / 180)),
  );
}

/// A route along [points], with a maneuver at every [turnEvery]th of them.
NavigateResponse _buildRoute(
  List<(double, double)> points, {
  required int turnEvery,
}) => NavigateResponse(
  shape: [
    for (final point in points.map(_place)) [point.lat, point.lon],
  ],
  maneuvers: [
    for (var i = 0; i < points.length; i += turnEvery)
      NavigateManeuver(instruction: 'Turn $i', length: 0, beginShapeIndex: i),
  ],
);

/// A navigation session fed with noisy positions.
class _Walk {
  _Walk(
    NavigateResponse route,
    int seed, {
    int? resumeIndex,
    List<(double, double)>? walked,
  }) : _random = math.Random(seed),
       _provider = navigationProvider(
         route,
         resumeManeuverIndex: resumeIndex,
         resumeBreadcrumb: [
           for (final point in (walked ?? const []).map(_place))
             Wpt(lat: point.lat, lon: point.lon),
         ],
       ) {
    addTearDown(_container.dispose);
    _container.listen(_provider, (_, _) {});
  }

  final _container = ProviderContainer();
  final math.Random _random;
  final NavigationProvider _provider;

  NavigationState get state => _container.read(_provider);
  bool get arrived =>
      state.currentManeuverIndex == state.response.maneuvers.length - 1;

  void walk(Iterable<(double, double)> path, {double accuracy = 8}) {
    double noise() => 10 * (_random.nextDouble() * 2 - 1);
    for (final (x, y) in path) {
      _container
          .read(_provider.notifier)
          .onPosition(_place((x + noise(), y + noise())), accuracy: accuracy);
    }
  }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  // Issue #1534: the end of a round trip lies where it starts.
  group('a round trip', () {
    const metersPerDegree = 111195.0;

    for (final length in [200.0, 800.0, 3000.0]) {
      final radius = length / (2 * math.pi);

      /// The point [along] metres into the loop, with GPS noise.
      Geographic at(double along, math.Random random) {
        double noise() => 10 * (random.nextDouble() * 2 - 1);
        final angle = along / radius;
        return Geographic(
          lat: 47 + (radius * math.sin(angle) + noise()) / metersPerDegree,
          lon:
              9 +
              (radius * (1 - math.cos(angle)) + noise()) /
                  (metersPerDegree * math.cos(47 * math.pi / 180)),
        );
      }

      final steps = length ~/ 10;
      final loop = NavigateResponse(
        shape: [
          for (var i = 0; i <= steps; i++)
            [
              47 +
                  radius *
                      math.sin(2 * math.pi * i / steps) /
                      metersPerDegree,
              9 +
                  radius *
                      (1 - math.cos(2 * math.pi * i / steps)) /
                      (metersPerDegree * math.cos(47 * math.pi / 180)),
            ],
        ],
        maneuvers: [
          const NavigateManeuver(
            instruction: 'Start',
            length: 0,
            beginShapeIndex: 0,
          ),
          NavigateManeuver(
            instruction: 'Arrive',
            length: 0,
            beginShapeIndex: steps,
          ),
        ],
      );

      /// Walks from [from] to [to] and returns where the arrival was reported,
      /// or null.
      double? walk(double from, double to, int seed) {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        final provider = navigationProvider(loop);
        container.listen(provider, (_, _) {});
        final random = math.Random(seed);
        final direction = to > from ? 1 : -1;
        for (var d = 0.0; d <= (to - from).abs(); d += 5) {
          final along = from + direction * d;
          container
              .read(provider.notifier)
              .onPosition(at(along, random), accuracy: 8);
          if (container.read(provider).currentManeuverIndex == 1) return along;
        }
        return null;
      }

      test('of $length m reports the arrival only at the end', () {
        for (var seed = 0; seed < 10; seed++) {
          expect(walk(0, length, seed), greaterThan(length - 60));
          // Starting just before the trailhead, on the last metres of the loop.
          expect(walk(-15, length, seed), greaterThan(length - 60));
        }
      });

      test('of $length m walked backwards reports no arrival', () {
        for (var seed = 0; seed < 10; seed++) {
          expect(walk(0, -length, seed), isNull);
        }
      });
    }
  });

  group('a square round trip', () {
    for (final length in [200.0, 400.0, 800.0]) {
      final side = length / 4;

      /// North, east, south and back west to the trailhead.
      (double, double) corner(double along) {
        final d = along % length;
        if (d < side) return (0, d);
        if (d < 2 * side) return (d - side, side);
        if (d < 3 * side) return (side, 3 * side - d);
        return (length - d, 0);
      }

      final loop = _buildRoute([
        for (var d = 0.0; d <= length; d += 10) corner(d),
      ], turnEvery: side ~/ 10);

      List<(double, double)> loopFrom(double from, double to) => [
        for (var d = from; d <= to; d += 5) corner(d),
      ];

      for (final away in [45.0, 60.0, 100.0]) {
        test('of $length m, reached from $away m beside its last leg', () {
          for (var seed = 0; seed < 20; seed++) {
            final session = _Walk(loop, seed);
            session.walk([
              for (var x = away; x > 0; x -= 5) (x, -5),
              ...loopFrom(0, side / 2),
            ]);
            expect(session.arrived, isFalse, reason: 'seed $seed');
            // The first corner is ahead, not one the approach skipped.
            expect(session.state.nextActionIndex, 1, reason: 'seed $seed');

            session.walk(loopFrom(side / 2, length - 50));
            expect(session.arrived, isFalse, reason: 'seed $seed');
            session.walk(loopFrom(length - 50, length));
            expect(session.arrived, isTrue, reason: 'seed $seed');
          }
        });
      }

      test('of $length m, with an inaccurate first position', () {
        for (var seed = 0; seed < 20; seed++) {
          final session = _Walk(loop, seed)
            ..walk([(50, -10)], accuracy: 30)
            ..walk(loopFrom(0, length - 50));
          expect(session.arrived, isFalse, reason: 'seed $seed');
          session.walk(loopFrom(length - 50, length));
          expect(session.arrived, isTrue, reason: 'seed $seed');
        }
      });

      test('of $length m, resumed at the trailhead', () {
        for (var seed = 0; seed < 20; seed++) {
          final session = _Walk(loop, seed, resumeIndex: 0)
            ..walk([for (var i = 0; i < 10; i++) (0, 0)])
            ..walk(loopFrom(0, length - 50));
          expect(session.arrived, isFalse, reason: 'seed $seed');
          session.walk(loopFrom(length - 50, length));
          expect(session.arrived, isTrue, reason: 'seed $seed');
        }
      });

      test('of $length m, joined halfway', () {
        for (var seed = 0; seed < 20; seed++) {
          final forwards = _Walk(loop, seed)
            ..walk(loopFrom(length / 2, length));
          expect(forwards.arrived, isTrue, reason: 'seed $seed');

          final backwards = _Walk(loop, seed)
            ..walk(loopFrom(0, length / 2).reversed);
          expect(backwards.arrived, isFalse, reason: 'seed $seed');
        }
      });

      test('of $length m, resumed after most of it', () {
        for (var seed = 0; seed < 20; seed++) {
          final session = _Walk(
            loop,
            seed,
            resumeIndex: 3,
            walked: loopFrom(0, length * 0.8),
          )..walk(loopFrom(length * 0.8, length));
          expect(session.arrived, isTrue, reason: 'seed $seed');
        }
      });

      test('of $length m, resumed after the arrival', () {
        for (var seed = 0; seed < 20; seed++) {
          final session = _Walk(loop, seed, resumeIndex: 4)
            ..walk([for (var i = 0; i < 10; i++) (0, 0)]);
          expect(session.arrived, isTrue, reason: 'seed $seed');
        }
      });

      test('of $length m there and back, reached from the side', () {
        final half = length / 2;
        (double, double) at(double d) => (0, d <= half ? d : length - d);
        final route = _buildRoute([
          for (var d = 0.0; d <= length; d += 10) at(d),
        ], turnEvery: half ~/ 10);
        for (var seed = 0; seed < 20; seed++) {
          final session = _Walk(route, seed)
            ..walk([for (var x = 60.0; x > 0; x -= 5) (x, 0)])
            ..walk([for (var d = 0.0; d <= length - 50; d += 5) at(d)]);
          expect(session.arrived, isFalse, reason: 'seed $seed');
          session.walk([for (var d = length - 50; d <= length; d += 5) at(d)]);
          expect(session.arrived, isTrue, reason: 'seed $seed');
        }
      });
    }
  });

  group('after leaving the trail', () {
    // 1 km north, 1 km east, 1 km south: the end is 1 km east of the start.
    (double, double) at(double along) {
      if (along < 1000) return (0, along);
      if (along < 2000) return (along - 1000, 1000);
      return (1000, 3000 - along);
    }

    final route = _buildRoute([
      for (var d = 0.0; d <= 3000; d += 20) at(d),
    ], turnEvery: 25); // Every 500 m.

    /// The distance between two positions: on foot, or by bike.
    var step = 0.0;

    /// Positions in a straight line.
    List<(double, double)> line((double, double) from, (double, double) to) {
      final (dx, dy) = (to.$1 - from.$1, to.$2 - from.$2);
      final steps = math.sqrt(dx * dx + dy * dy) ~/ step;
      return [
        for (var i = 1; i <= steps; i++)
          (from.$1 + dx * i / steps, from.$2 + dy * i / steps),
      ];
    }

    List<(double, double)> along(double from, double to) => [
      for (var d = from; d <= to; d += step) at(d),
    ];

    void forEach(NavigateResponse route, void Function(_Walk session) body) {
      for (step in [3, 8, 15, 25]) {
        for (var seed = 0; seed < 20; seed++) {
          printOnFailure('step $step, seed $seed');
          body(_Walk(route, seed));
        }
      }
    }

    test('a shortcut straight to the end arrives', () {
      forEach(route, (session) {
        session
          ..walk(along(0, 200))
          ..walk(line(at(200), (900, 60)));
        expect(session.arrived, isFalse);

        // The last metres come from the side, not along the trail.
        session.walk([...line((900, 60), at(3000)), at(3000)]);
        expect(session.arrived, isTrue);
      });
    });

    test('a shortcut to a later part continues there', () {
      forEach(route, (session) {
        session
          ..walk(along(0, 200))
          ..walk(line(at(200), at(2200)))
          ..walk(along(2200, 2300));
        expect(session.state.nextActionIndex, 5);
        expect(session.state.metersToNextAction, closeTo(200, 40));

        session.walk(along(2300, 3000));
        expect(session.arrived, isTrue);
      });
    });

    test('crossing the trail or walking it backwards changes nothing', () {
      forEach(route, (session) {
        session
          ..walk(along(0, 200))
          ..walk(line(at(200), (500, 800)))
          ..walk(line((500, 800), (500, 1200)));
        expect(session.state.nextActionIndex, 1);

        session
          ..walk(line((500, 1200), (800, 1200)))
          ..walk(line((800, 1200), at(1800)))
          ..walk(along(1200, 1800).reversed);
        expect(session.state.nextActionIndex, lessThan(3));
      });
    });

    test('passing the end on the way to the trailhead is no arrival', () {
      forEach(route, (session) {
        session
          ..walk(line((1200, -100), at(3000)))
          ..walk(line(at(3000), at(0)))
          ..walk(along(0, 200));
        expect(session.arrived, isFalse);
        expect(session.state.nextActionIndex, 1);
      });
    });

    test('there and back, the way out is taken for the way out', () {
      (double, double) there(double d) => (0, d <= 1500 ? d : 3000 - d);
      final outAndBack = _buildRoute([
        for (var d = 0.0; d <= 3000; d += 20) there(d),
      ], turnEvery: 25);
      List<(double, double)> walked(double from, double to) => [
        for (var d = from; d <= to; d += step) there(d),
      ];

      // A detour of 700 m beside the way out, then on.
      forEach(outAndBack, (session) {
        session
          ..walk(walked(0, 200))
          ..walk(line(there(200), (300, 500)))
          ..walk(line((300, 500), there(900)))
          ..walk(walked(900, 980));
        expect(session.state.nextActionIndex, 2);
      });

      // Turned round early, off the trail, and back on the return leg.
      forEach(outAndBack, (session) {
        session
          ..walk(walked(0, 900))
          ..walk(line(there(900), (300, 700)))
          ..walk(line((300, 700), there(2500)))
          ..walk(walked(2500, 2620));
        expect(session.state.nextActionIndex, 6);
      });
    });

    test('passing the end does not end the navigation', () {
      forEach(route, (session) {
        session
          ..walk(along(0, 200))
          ..walk(line(at(200), at(3000)))
          ..walk(line(at(3000), at(600)))
          ..walk(along(600, 720));
        expect(session.arrived, isFalse);
        expect(session.state.nextActionIndex, 2);
      });
    });
  });

  group('a resumed recording', () {
    const noRoute = NavigateResponse(maneuvers: [], shape: []);
    // The last point before the app was closed, ten minutes ago.
    final before = [
      Wpt(
        lat: 47,
        lon: 9,
        time: DateTime.now().subtract(const Duration(minutes: 10)),
      ),
    ];
    const farAway = Geographic(lat: 47.005, lon: 9);

    NavigationState resume(
      void Function(Navigation notifier) walk, {
      List<int>? segmentStarts,
    }) {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final provider = navigationProvider(
        noRoute,
        resumeBreadcrumb: before,
        resumeSegmentStarts: segmentStarts,
      );
      container.listen(provider, (_, _) {});
      walk(container.read(provider.notifier));
      return container.read(provider);
    }

    test('starts a new segment after a gap, then continues it', () {
      final state = resume((notifier) {
        notifier.onPosition(farAway, mayFollowGap: true);
        notifier.onPosition(const Geographic(lat: 47.0051, lon: 9));
      });

      expect(state.breadcrumb, hasLength(3));
      expect(state.segmentStarts, [1]);
    });

    test('continues the segment when the user is still nearby', () {
      final state = resume(
        (notifier) => notifier.onPosition(
          const Geographic(lat: 47.0002, lon: 9),
          mayFollowGap: true,
        ),
      );

      expect(state.segmentStarts, isEmpty);
    });

    test('marks no gap unless one is possible, as after a pause', () {
      final state = resume((notifier) => notifier.onPosition(farAway));

      expect(state.segmentStarts, isEmpty);
    });

    test('keeps earlier gaps', () {
      final state = resume((_) {}, segmentStarts: [4, 9]);

      expect(state.segmentStarts, [4, 9]);
    });
  });

  group('NavigationNotifier', () {
    late ProviderContainer container;
    late NavigateResponse response;

    setUp(() {
      response = _buildSampleResponse();
      container = ProviderContainer();
    });

    tearDown(() {
      container.dispose();
    });

    test(
      'initial state: currentManeuverIndex is 0 and breadcrumb is empty',
      () {
        final state = container.read(navigationProvider(response));
        expect(state.currentManeuverIndex, 0);
        expect(state.breadcrumb, isEmpty);
      },
    );

    test(
      'onPosition far from maneuver 1 target: index stays at 0, one breadcrumb appended',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        notifier.onPosition(_farFromManeuver1);

        final state = container.read(navigationProvider(response));
        expect(state.currentManeuverIndex, 0);
        expect(state.breadcrumb.length, 1);
        expect(_asGeo(state.breadcrumb[0]), _farFromManeuver1);
      },
    );

    test(
      'onPosition within 30 m of shape[maneuver1.beginShapeIndex] advances index to 1',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        notifier.onPosition(_nearManeuver1);

        final state = container.read(navigationProvider(response));
        expect(state.currentManeuverIndex, 1);
      },
    );

    test(
      'breadcrumb keeps a stable list identity across appends; '
      'breadcrumbLength is the change signal',
      () {
        // The per-fix O(1) append contract: the state exposes ONE view object
        // for the whole session (listeners must key on breadcrumbLength, the
        // screen's GeoJSON updater relies on this), and every append bumps
        // breadcrumbLength in the emitted state.
        final notifier = container.read(navigationProvider(response).notifier);
        final before = container.read(navigationProvider(response));
        expect(before.breadcrumbLength, 0);

        notifier.onPosition(_farFromManeuver1);
        final after1 = container.read(navigationProvider(response));
        notifier.onPosition(_farFromManeuver1);
        final after2 = container.read(navigationProvider(response));

        expect(identical(before.breadcrumb, after1.breadcrumb), isTrue);
        expect(identical(after1.breadcrumb, after2.breadcrumb), isTrue);
        expect(after1.breadcrumbLength, 1);
        expect(after2.breadcrumbLength, 2);
        expect(after2.breadcrumb.length, 2);
      },
    );

    test(
      'onPosition returns true exactly when the maneuver index advances',
      () {
        // The screen persists on advance using this return value instead of a
        // before/after pair of provider reads — it must track state exactly.
        final notifier = container.read(navigationProvider(response).notifier);

        expect(notifier.onPosition(_farFromManeuver1), isFalse);
        expect(notifier.onPosition(_nearManeuver1), isTrue);
        expect(notifier.onPosition(_nearManeuver1), isFalse);
      },
    );

    test(
      'onPosition at last maneuver does not throw and does not advance further',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        // Advance to last maneuver (index 2) by calling onPosition twice near
        // each successive target.
        const nearManeuver1 = Geographic(lat: 47.00301, lon: 9.000);
        const nearManeuver2 = Geographic(lat: 47.00601, lon: 9.000);
        notifier.onPosition(nearManeuver1); // advances to 1
        notifier.onPosition(nearManeuver2); // advances to 2 (last)

        expect(
          container.read(navigationProvider(response)).currentManeuverIndex,
          2,
        );

        // Calling onPosition again at the last maneuver must not throw and must
        // not change the index beyond the last.
        expect(
          () => notifier.onPosition(const Geographic(lat: 47.009, lon: 9.000)),
          returnsNormally,
        );
        expect(
          container.read(navigationProvider(response)).currentManeuverIndex,
          2,
        );
      },
    );

    test(
      'advancement is forward-only: near earlier maneuver never decrements',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        // Advance to index 1 first.
        notifier.onPosition(_nearManeuver1);
        expect(
          container.read(navigationProvider(response)).currentManeuverIndex,
          1,
        );

        // A position near shape[0] (maneuver 0 target) must NOT decrement index.
        notifier.onPosition(const Geographic(lat: 47.000, lon: 9.000));
        expect(
          container.read(navigationProvider(response)).currentManeuverIndex,
          1,
        );
      },
    );

    test(
      'onPosition near maneuver 2 from index 0 skips maneuver 1 and advances directly to index 2',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        // Single fix near shape[6] (maneuver 2 begin) while still at index 0.
        // Along-track projection must advance past the skipped maneuver 1.
        notifier.onPosition(_nearManeuver2);

        expect(
          container.read(navigationProvider(response)).currentManeuverIndex,
          2,
        );
      },
    );

    test(
      'onPosition projecting to route midpoint before maneuver 1 does not advance',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        // ~178 m along-track — well under maneuver 1's ~333 m minus the 30 m
        // along-track buffer.
        notifier.onPosition(_midpointBeforeManeuver1);

        expect(
          container.read(navigationProvider(response)).currentManeuverIndex,
          0,
        );
      },
    );

    test(
      'onPosition exactly on maneuver 2 vertex projects to its cumulative distance and advances to index 2',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        // A position exactly on shape[6] projects to ~667 m along-track (within
        // a few meters of maneuver 2's cumulative distance), reaching maneuver 2.
        notifier.onPosition(_exactlyManeuver2);

        expect(
          container.read(navigationProvider(response)).currentManeuverIndex,
          2,
        );
      },
    );

    test(
      'onPosition with recordBreadcrumb: false does not append to breadcrumb '
      '(simulates a fix received while paused/stationary)',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        notifier.onPosition(_farFromManeuver1, recordBreadcrumb: false);

        final state = container.read(navigationProvider(response));
        expect(state.breadcrumb, isEmpty);
      },
    );

    test(
      'onPosition with recordBreadcrumb: false still advances maneuver index '
      '(pausing must not stop turn-by-turn progress tracking)',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        notifier.onPosition(_nearManeuver1, recordBreadcrumb: false);

        final state = container.read(navigationProvider(response));
        expect(state.currentManeuverIndex, 1);
        expect(state.breadcrumb, isEmpty);
      },
    );

    test(
      'onPosition with recordBreadcrumb defaulting to true appends to '
      'breadcrumb (simulates a fix received while unpaused/moving)',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        notifier.onPosition(_farFromManeuver1);

        final state = container.read(navigationProvider(response));
        expect(state.breadcrumb.length, 1);
        expect(_asGeo(state.breadcrumb[0]), _farFromManeuver1);
      },
    );

    test(
      'each onPosition call appends exactly one Geographic to breadcrumb',
      () {
        final notifier = container.read(navigationProvider(response).notifier);

        const p1 = Geographic(lat: 47.001, lon: 9.001);
        const p2 = Geographic(lat: 47.002, lon: 9.002);
        const p3 = Geographic(lat: 47.003, lon: 9.003);

        notifier.onPosition(p1);
        notifier.onPosition(p2);
        notifier.onPosition(p3);

        final breadcrumb = container
            .read(navigationProvider(response))
            .breadcrumb;
        expect(breadcrumb.length, 3);
        expect(_asGeo(breadcrumb[0]), p1);
        expect(_asGeo(breadcrumb[1]), p2);
        expect(_asGeo(breadcrumb[2]), p3);
      },
    );
  });

  group('NavigationNotifier recording mode (empty response)', () {
    test(
      'empty NavigateResponse resolves to an empty state without throwing, '
      'then a fed position still appends to the breadcrumb',
      () {
        const emptyResponse = NavigateResponse(maneuvers: [], shape: []);
        final container = ProviderContainer();
        addTearDown(container.dispose);

        expect(
          () => container.read(navigationProvider(emptyResponse)),
          returnsNormally,
        );

        final state = container.read(navigationProvider(emptyResponse));
        expect(state.currentManeuverIndex, 0);
        expect(state.breadcrumb, isEmpty);

        final notifier = container.read(
          navigationProvider(emptyResponse).notifier,
        );
        expect(
          () => notifier.onPosition(const Geographic(lat: 47.0, lon: 9.0)),
          returnsNormally,
        );

        final afterState = container.read(navigationProvider(emptyResponse));
        expect(afterState.breadcrumb.length, 1);
        expect(afterState.currentManeuverIndex, 0);
      },
    );
  });

  group('NavigationNotifier hairpin route handling', () {
    test(
      'a single noisy fix near a hairpin apex does not skip ahead to the '
      'exit leg maneuvers',
      () {
        final hairpinResponse = _buildHairpinResponse();
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(
          navigationProvider(hairpinResponse).notifier,
        );
        final shape = hairpinResponse.shapeAsGeographic;

        // Walk the first 10 points of the entry leg for real — advances past
        // maneuver 1 ("Continue up entry leg", beginShapeIndex 5).
        for (var i = 0; i <= 9; i++) {
          notifier.onPosition(shape[i]);
        }
        expect(
          container
              .read(navigationProvider(hairpinResponse))
              .currentManeuverIndex,
          1,
        );

        // One noisy fix near shape[10], offset toward the exit leg by ~11 m
        // — spatially closer to the exit leg's same-latitude point than to
        // the entry leg it's actually on. The old nearest-point projection
        // would snap onto the exit leg and skip straight to maneuver 3 or 4.
        final apex = shape[10];
        notifier.onPosition(Geographic(lat: apex.lat, lon: apex.lon + 0.00015));

        expect(
          container
              .read(navigationProvider(hairpinResponse))
              .currentManeuverIndex,
          1,
          reason:
              'a single noisy fix near the apex must not skip past the '
              'switchback turn maneuvers onto the exit leg',
        );
      },
    );
  });

  group('NavigationNotifier narrow out-and-back spur handling', () {
    test(
      'sustained wide-cornering fixes at bike speed through the spur apex '
      'do not skip ahead to the return-leg maneuvers',
      () {
        final spurResponse = _buildNarrowSpurResponse();
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(
          navigationProvider(spurResponse).notifier,
        );
        final shape = spurResponse.shapeAsGeographic;

        // Walk the outbound leg for real, at bike speed — advances past
        // "Approach turnaround" (beginShapeIndex 25... reached later, so
        // just past "Start" for now).
        for (var i = 0; i <= 18; i++) {
          notifier.onPosition(shape[i], speed: 6.0);
        }

        // A burst of wide-cornering fixes through the danger zone — offset
        // enough to exceed even the speed-adjusted off-route threshold for
        // several consecutive fixes, as a bike's wider turning radius
        // plausibly would on a spur originally recorded on foot. The old
        // behavior would let this snap onto the return leg's identical
        // coordinates and report the route as finished.
        for (var i = 19; i <= 22; i++) {
          final wide = Geographic(
            lat: shape[i].lat,
            lon: shape[i].lon + 0.0009, // ~68 m east
          );
          notifier.onPosition(wide, speed: 6.0);
        }

        // Resume tracking correctly along the real outbound leg, up to (but
        // not through) the turnaround.
        for (var i = 23; i <= 29; i++) {
          notifier.onPosition(shape[i], speed: 6.0);
        }

        final currentIndex = container
            .read(navigationProvider(spurResponse))
            .currentManeuverIndex;

        expect(
          currentIndex,
          lessThan(2),
          reason:
              'must still be on/before "Approach turnaround" — a false '
              'snap onto the return leg would have skipped straight to the '
              '"On the return leg" or "Arrive" maneuvers',
        );
      },
    );
  });

  group('next action', () {
    late ProviderContainer container;

    setUp(() => container = ProviderContainer());
    tearDown(() => container.dispose());

    NavigationState read(NavigateResponse r, {int? resume}) =>
        container.read(navigationProvider(r, resumeManeuverIndex: resume));

    Navigation notifierOf(NavigateResponse r, {int? resume}) => container.read(
      navigationProvider(r, resumeManeuverIndex: resume).notifier,
    );

    test('before any fix the next action is the first real one', () {
      final state = read(_northRoute());
      expect(state.nextActionIndex, 1);
      expect(state.metersToNextAction, isNull);
    });

    test('the distance counts down while the turn is ahead', () {
      final r = _northRoute();
      final notifier = notifierOf(r);

      for (final (at, expected) in [(50, 150), (100, 100), (150, 50)]) {
        notifier.onPosition(_northAt(at));
        final state = read(r);
        expect(state.nextActionIndex, 1);
        expect(state.metersToNextAction, closeTo(expected, 2));
      }

      notifier.onPosition(_northAt(190));
      final state = read(r);
      expect(state.nextActionIndex, 1);
      expect(state.metersToNextAction, closeTo(10, 2));
      expect(state.currentManeuverIndex, 1);
    });

    test('the next action moves on only after the turn is passed', () {
      final r = _northRoute();
      final notifier = notifierOf(r);
      for (final m in [50.0, 100, 150, 190]) {
        notifier.onPosition(_northAt(m));
      }

      notifier.onPosition(_northAt(205));
      var state = read(r);
      expect(state.nextActionIndex, 1);
      expect(state.metersToNextAction, closeTo(0, 2));

      notifier.onPosition(_northAt(212));
      state = read(r);
      expect(state.nextActionIndex, 3, reason: 'the continue at 400 is skipped');
      expect(state.metersToNextAction, closeTo(388, 2));
    });

    test('jitter back across the junction does not move it back', () {
      final r = _northRoute();
      final notifier = notifierOf(r);
      for (final m in [50.0, 100, 150, 190, 205, 212, 198]) {
        notifier.onPosition(_northAt(m));
      }
      expect(read(r).nextActionIndex, 3);
    });

    test('passing the fork skips the mid-route start', () {
      final r = _northRoute();
      final notifier = notifierOf(r);
      for (var m = 50.0; m <= 600; m += 50) {
        notifier.onPosition(_northAt(m));
      }
      expect(read(r).nextActionIndex, 3);

      notifier.onPosition(_northAt(650));
      expect(read(r).nextActionIndex, 5);
    });

    test('a first fix far along jumps over several maneuvers', () {
      final r = _northRoute();
      notifierOf(r).onPosition(_northAt(650));
      final state = read(r);
      expect(state.nextActionIndex, 5);
      expect(state.currentManeuverIndex, 3);
    });

    test('resume starts at the saved maneuver and the first fix corrects it', () {
      final r = _northRoute();
      var state = read(r, resume: 3);
      expect(state.nextActionIndex, 3);
      expect(state.metersToNextAction, isNull);

      // The matcher keeps a resumed session near the saved maneuver instead
      // of stepping back onto the first fix, so only the bound is exact.
      notifierOf(r, resume: 3).onPosition(_northAt(590));
      state = read(r, resume: 3);
      expect(state.nextActionIndex, 3);
      expect(state.metersToNextAction, inInclusiveRange(0, 15));
    });

    test('resume at a non-action maneuver starts at the next action', () {
      expect(read(_northRoute(), resume: 2).nextActionIndex, 3);
    });

    test('arrival makes the destination the next action', () {
      final r = _northRoute();
      final notifier = notifierOf(r);
      for (final m in [50.0, 100, 150, 200, 300, 400, 500, 600, 700, 800, 900]) {
        notifier.onPosition(_northAt(m));
      }
      notifier.onPosition(_northAt(975));
      final state = read(r);
      expect(state.currentManeuverIndex, 6);
      expect(state.nextActionIndex, 6);
    });

    test('a last turn close to the end hands over to the destination early', () {
      final r = _northRoute(
        maneuvers: const [(0, 1), (200, 15), (985, 10), (1000, 4)],
      );
      final notifier = notifierOf(r);
      for (var m = 50.0; m <= 950; m += 50) {
        notifier.onPosition(_northAt(m));
      }
      expect(read(r).nextActionIndex, 2);

      notifier.onPosition(_northAt(972));
      final state = read(r);
      expect(state.currentManeuverIndex, 3);
      expect(state.nextActionIndex, 3);
    });

    test('a second turn right behind the first shows before it is reached', () {
      final r = _northRoute(
        maneuvers: const [(0, 1), (200, 15), (206, 10), (1000, 4)],
      );
      final notifier = notifierOf(r);
      for (final m in [50.0, 100, 150, 190]) {
        notifier.onPosition(_northAt(m));
      }
      expect(read(r).nextActionIndex, 1);

      notifier.onPosition(_northAt(204));
      expect(read(r).nextActionIndex, 2);
    });

    test('an empty response has no next action and does not throw', () {
      const empty = NavigateResponse(maneuvers: [], shape: []);
      expect(read(empty).nextActionIndex, 0);
      notifierOf(empty).onPosition(const Geographic(lat: 47, lon: 9));
      expect(read(empty).nextActionIndex, 0);
      expect(read(empty).metersToNextAction, isNull);
    });

    test('recordBreadcrumb false still updates the next action', () {
      final r = _northRoute();
      notifierOf(r).onPosition(_northAt(50), recordBreadcrumb: false);
      final state = read(r);
      expect(state.breadcrumbLength, 0);
      expect(state.metersToNextAction, closeTo(150, 2));
    });
  });
}

/// Metres per degree of latitude on the sphere the matcher measures on.
const _metersPerDegree = 6371008.8 * 3.141592653589793 / 180;

Geographic _northAt(num meters) =>
    Geographic(lat: 47 + meters / _metersPerDegree, lon: 9);

/// A straight route north with a vertex every metre and [maneuvers] given as
/// (distance along the route, Valhalla type).
NavigateResponse _northRoute({
  List<(int, int)> maneuvers = const [
    (0, 1),
    (200, 15),
    (400, 8),
    (600, 22),
    (700, 2),
    (800, 10),
    (1000, 4),
  ],
}) {
  return NavigateResponse(
    shape: [
      for (var m = 0; m <= 1000; m++) [47 + m / _metersPerDegree, 9.0],
    ],
    maneuvers: [
      for (final (at, type) in maneuvers)
        NavigateManeuver(
          instruction: 'm$type',
          length: 0,
          beginShapeIndex: at,
          type: type,
        ),
    ],
  );
}
