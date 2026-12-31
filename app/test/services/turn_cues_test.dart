import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geobase/geobase.dart' show Geographic;
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/provider/navigation_provider.dart';
import 'package:wanderer/services/off_route_alert.dart';
import 'package:wanderer/services/turn_cues.dart';

Geographic _at(double north, {double east = 0}) =>
    Geographic(lat: north / 111195, lon: east / 111195);

/// Distance along the route, Valhalla type.
const _turns = [
  (0, 1),
  (200, 10),
  (400, 15),
  (420, 10), // right behind the one before
  (600, 8), // straight on, nothing to do
  (800, 15),
  (1000, 4),
];

void main() {
  late List<String> calls;
  late List<String> imminent;
  late bool enabled;
  late TurnCues cues;

  TurnCues create({int? lastCued, List<(int, int)> turns = _turns}) => TurnCues(
    route: NavigateResponse(
      shape: [
        for (var m = 0; m <= 1000; m += 10) [m / 111195, 0.0],
      ],
      maneuvers: [
        for (final (at, type) in turns)
          NavigateManeuver(
            instruction: '$at',
            length: 0,
            beginShapeIndex: at ~/ 10,
            type: type,
          ),
      ],
    ),
    lastCued: lastCued,
    isEnabled: () => enabled,
    onCue: (maneuver, meters, then, thenMeters) => calls.add(
      '${maneuver.instruction}'
      '${then == null ? '' : '+${then.instruction} after ${thenMeters.round()}'}'
      ' in ${meters.round()}',
    ),
    onImminent: (maneuver, then, thenMeters) => imminent.add(
      '${maneuver.instruction}'
      '${then == null ? '' : '+${then.instruction} after ${thenMeters.round()}'}',
    ),
    onPassed: () => calls.add('passed'),
  );

  setUp(() {
    calls = [];
    imminent = [];
    enabled = true;
    cues = create();
  });

  /// Walks [from] to [to], both in metres along the route, with the state the
  /// `Navigation` provider would report.
  void walk(
    int from,
    int to, {
    double? speed = 1.3,
    bool paused = false,
    bool onTrail = true,
    List<(int, int)> turns = _turns,
  }) {
    for (var m = from; m <= to; m += 5) {
      final next = turns.indexWhere(
        (t) => (t.$2 != 1 && t.$2 != 8) && m < t.$1 + 10,
      );
      cues.onPosition(
        _at(m.toDouble()),
        next: next < 0 ? turns.length - 1 : next,
        meters: (turns[next < 0 ? turns.length - 1 : next].$1 - m)
            .clamp(0, 1000)
            .toDouble(),
        speed: speed,
        paused: paused,
        onTrail: onTrail,
      );
    }
  }

  test('announces each turn once and clears it when passed', () {
    walk(0, 1000);

    // Not the straight one at 600 and not the end at 1000. The two at 400 and
    // 420 come together.
    expect(calls, [
      '200 in 40',
      'passed',
      '400+420 after 20 in 40',
      'passed',
      '800 in 40',
      'passed',
    ]);
  });

  test('comes earlier the faster the user is, within limits', () {
    walk(0, 190, speed: 4);
    expect(calls, ['200 in 120']);

    calls.clear();
    cues = create();
    walk(0, 190, speed: 12);
    expect(calls, ['200 in 150']);
  });

  test('an unknown speed counts as slow', () {
    for (final speed in [null, -1.0, double.nan]) {
      calls.clear();
      cues = create();
      walk(0, 190, speed: speed);
      expect(calls, ['200 in 40']);
    }
  });

  test('a turn that was skipped is not announced', () {
    walk(0, 100);
    walk(500, 790);

    expect(calls, ['800 in 40']);
  });

  test('stays silent while paused', () {
    walk(0, 210, paused: true);
    expect(calls, isEmpty);

    walk(215, 390);
    expect(calls, ['400+420 after 20 in 40']);
  });

  test('stays silent off the trail and clears the cue shown', () {
    walk(0, 170);
    expect(calls, ['200 in 40']);

    walk(370, 390, onTrail: false);
    expect(calls, ['200 in 40', 'passed']);

    walk(500, 790);
    expect(calls.last, '800 in 40');
    expect(calls, hasLength(3));
  });

  test('ignores a distance that cannot be right', () {
    // Still 25 m to go along the route, but the user stands 300 m beside it.
    cues.onPosition(
      _at(175, east: 300),
      next: 1,
      meters: 25,
      speed: 1.3,
      paused: false,
      onTrail: true,
    );

    expect(calls, isEmpty);
  });

  test('a restart does not repeat a cue', () {
    walk(0, 170);
    expect(cues.lastCued, 1);

    calls.clear();
    cues = create(lastCued: 1);
    walk(170, 370);

    expect(calls, ['400+420 after 20 in 40']);
  });

  test('stays silent when switched off, and starts when switched on', () {
    enabled = false;
    walk(0, 700);
    expect(calls, isEmpty);

    enabled = true;
    walk(700, 770);
    expect(calls, ['800 in 40']);
  });

  test('starts again when the user turns out to be further back', () {
    walk(700, 790);
    expect(calls, ['800 in 40']);

    walk(0, 190);
    expect(calls, ['800 in 40', 'passed', '200 in 40']);
  });

  /// Rides past turns [gap] metres apart with a position every 5 seconds and
  /// returns how many seconds before each turn it was first announced.
  List<double> warnings({
    required int gap,
    required double speed,
    required double offset,
    Map<String, double>? calledOut,
  }) {
    const count = 6;
    final turns = [for (var i = 0; i < count; i++) 200 + i * gap];
    final end = turns.last + 300;
    final route = NavigateResponse(
      shape: [
        for (var m = 0; m <= end; m++) [m / 111195, 0.0],
      ],
      maneuvers: [
        const NavigateManeuver(
          instruction: 'start',
          length: 0,
          beginShapeIndex: 0,
          type: 1,
        ),
        for (final at in turns)
          NavigateManeuver(
            instruction: '$at',
            length: 0,
            beginShapeIndex: at,
            type: 10,
          ),
        NavigateManeuver(
          instruction: 'end',
          length: 0,
          beginShapeIndex: end,
          type: 4,
        ),
      ],
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final provider = navigationProvider(route);
    container.listen(provider, (_, _) {});

    var along = offset;
    final first = <String, double>{};
    final subject = TurnCues(
      route: route,
      lastCued: null,
      isEnabled: () => true,
      onCue: (maneuver, _, then, _) {
        for (final announced in [maneuver, ?then]) {
          final at = double.parse(announced.instruction);
          first.putIfAbsent(announced.instruction, () => (at - along) / speed);
        }
      },
      onImminent: (maneuver, _, _) => calledOut?.putIfAbsent(
        maneuver.instruction,
        () => (double.parse(maneuver.instruction) - along) / speed,
      ),
      onPassed: () {},
    );
    for (; along < end; along += 5 * speed) {
      container
          .read(provider.notifier)
          .onPosition(_at(along), speed: speed, accuracy: 5);
      final state = container.read(provider);
      subject.onPosition(
        _at(along),
        next: state.nextActionIndex,
        meters: state.metersToNextAction,
        speed: speed,
        paused: false,
        onTrail: true,
      );
    }
    return [for (final at in turns) first['$at'] ?? double.negativeInfinity];
  }

  test('calls each announced turn out once more right before it', () {
    walk(0, 1000);
    expect(imminent, ['200', '400', '420', '800']);
  });

  test('calls two turns out together that leave no time in between', () {
    walk(0, 1000, speed: 5);
    expect(imminent, ['200', '400+420 after 20', '800']);
  });

  test('calls two turns out together that are almost one on foot', () {
    const turns = [(0, 1), (200, 10), (210, 15), (1000, 4)];
    cues = create(turns: turns);
    walk(0, 300, turns: turns, speed: 1);
    expect(calls, ['200+210 after 10 in 40', 'passed']);
    expect(imminent, ['200+210 after 10']);
  });

  test('says a turn in a row of close ones no more than twice', () {
    const turns = [(0, 1), (200, 10), (210, 15), (240, 10), (1000, 4)];
    for (final speed in [1.3, 1.5, 4.0]) {
      calls = [];
      imminent = [];
      cues = create(turns: turns);
      walk(0, 400, turns: turns, speed: speed);
      final said = [...calls, ...imminent].join(' ');
      for (final turn in ['200', '210', '240']) {
        expect(
          turn.allMatches(said).length,
          inInclusiveRange(1, 2),
          reason: '$turn at $speed: $calls $imminent',
        );
      }
    }
  });

  test('a turn called out leads no other cue when the speed changes', () {
    const turns = [(0, 1), (200, 10), (220, 15), (260, 10), (1000, 4)];
    cues = create(turns: turns);
    walk(0, 210, turns: turns);
    expect(imminent, ['200', '220']);
    walk(215, 300, turns: turns, speed: 3);
    expect(calls, ['200+220 after 20 in 40', '260 in 40', 'passed']);
  });

  test('does not call out a turn whose cue came only just before', () {
    walk(190, 215);
    expect(calls, ['200 in 10', 'passed']);
    expect(imminent, isEmpty);
  });

  test('does not call out while paused, off the trail or switched off', () {
    walk(0, 170);
    walk(175, 200, paused: true);
    expect(imminent, isEmpty);

    cues = create();
    walk(0, 170);
    walk(175, 200, onTrail: false);
    expect(imminent, isEmpty);

    cues = create();
    walk(0, 170);
    enabled = false;
    walk(175, 200);
    expect(imminent, isEmpty);
  });

  test('a restart between cue and turn calls nothing out', () {
    cues = create(lastCued: 1);
    walk(170, 200);
    expect(calls, isEmpty);
    expect(imminent, isEmpty);
  });

  test('calls out again when the user turns out to be further back', () {
    walk(0, 215);
    walk(100, 200);
    expect(imminent, ['200', '200']);
  });

  for (final (name, speed) in [
    ('on foot', 1.3),
    ('running', 3.0),
    ('by bike', 5.0),
    ('by fast bike', 8.0),
  ]) {
    test('a turn is called out in the last seconds before it $name', () {
      for (var offset = 0.0; offset < 5 * speed; offset += speed / 2) {
        final calledOut = <String, double>{};
        warnings(gap: 300, speed: speed, offset: offset, calledOut: calledOut);
        expect(calledOut, hasLength(6), reason: 'offset $offset');
        for (final seconds in calledOut.values) {
          expect(seconds, inInclusiveRange(0, 12), reason: 'offset $offset');
        }
      }
    });
  }

  for (final (name, speed) in [('on foot', 1.3), ('by bike', 5.0)]) {
    test('turns that follow each other are announced in time $name', () {
      for (final gap in [20, 32, 45, 60, 80, 90, 120, 150]) {
        // Several turns between two positions cannot all be announced.
        if (gap < 5 * speed) continue;
        for (var offset = 0.0; offset < 5 * speed; offset += speed / 2) {
          final seconds = warnings(gap: gap, speed: speed, offset: offset);
          for (final (i, warning) in seconds.indexed) {
            expect(
              warning,
              greaterThanOrEqualTo(8),
              reason: 'turn ${i + 1}, $gap m apart, offset $offset',
            );
          }
        }
      }
    });
  }

  // 1 km north, 1 km east, 1 km south, with a turn every 200 m. Until a user is
  // seen to follow the trail again, the matcher still names the old turn.
  test('after a shortcut only turns that are really ahead are announced', () {
    (double, double) at(double m) {
      if (m < 1000) return (m, 0);
      if (m < 2000) return (1000, m - 1000);
      return (3000 - m, 1000);
    }

    Geographic place((double, double) p) => _at(p.$1, east: p.$2);
    final route = NavigateResponse(
      shape: [
        for (var m = 0.0; m <= 3000; m += 10)
          [place(at(m)).lat, place(at(m)).lon],
      ],
      maneuvers: [
        for (var i = 0; i <= 15; i++)
          NavigateManeuver(
            instruction: '${i * 200}',
            length: 0,
            beginShapeIndex: i * 20,
            type: i == 0
                ? 1
                : i == 15
                ? 4
                : 10,
          ),
      ],
    );

    for (final (speed, seconds) in [(1.3, 1), (1.3, 5), (5.0, 1), (5.0, 5)]) {
      final step = speed * seconds;
      for (var leave = 100.0; leave < 700; leave += 145) {
        for (final rejoin in [2130.0, 2390.0]) {
          final container = ProviderContainer();
          addTearDown(container.dispose);
          final provider = navigationProvider(route);
          container.listen(provider, (_, _) {});
          final trail = OffRouteAlert(
            trail: route.shapeAsGeographic,
            isEnabled: () => true,
            onLeft: (_) {},
            onReturned: () {},
          );
          addTearDown(trail.dispose);

          double? along;
          final announced = <String>[];
          final reason = '$speed m/s, every $seconds s, $leave to $rejoin';
          final subject = TurnCues(
            route: route,
            lastCued: null,
            isEnabled: () => true,
            onCue: (maneuver, meters, _, _) {
              announced.add(maneuver.instruction);
              // Null for a short while around the shortcut's ends.
              if (along == null) return;
              final ahead = double.parse(maneuver.instruction) - along;
              expect(ahead, closeTo(meters, 20), reason: reason);
            },
            onImminent: (_, _, _) {},
            onPassed: () {},
          );
          var now = DateTime(2026);
          void go((double, double) p) {
            now = now.add(Duration(seconds: seconds));
            final pos = place(p);
            container
                .read(provider.notifier)
                .onPosition(pos, speed: speed, accuracy: 5);
            trail.onPosition(pos, accuracy: 5, paused: false, at: now);
            final state = container.read(provider);
            subject.onPosition(
              pos,
              next: state.nextActionIndex,
              meters: state.metersToNextAction,
              speed: speed,
              paused: false,
              onTrail: trail.isOnTrail,
            );
          }

          for (var m = 0.0; m < leave; m += step) {
            along = m;
            go(at(m));
          }
          along = null;
          final (n, e) = at(leave);
          final (toN, toE) = at(rejoin);
          for (var d = 0.0; d < 1; d += step / 1000) {
            go((n + d * (toN - n), e + d * (toE - e)));
          }
          final before = announced.length;
          for (var m = rejoin; m < 2900; m += step) {
            along = m;
            go(at(m));
          }
          expect(announced.skip(before), containsAllInOrder(['2600', '2800']));
        }
      }
    }
  });

  test('a route without a shape announces nothing', () {
    TurnCues(
      route: const NavigateResponse(maneuvers: [], shape: []),
      lastCued: null,
      isEnabled: () => true,
      onCue: (_, _, _, _) => calls.add('cue'),
      onImminent: (_, _, _) => calls.add('imminent'),
      onPassed: () {},
    ).onPosition(
      _at(0),
      next: 0,
      meters: 10,
      speed: 1,
      paused: false,
      onTrail: true,
    );

    expect(calls, isEmpty);
  });
}
