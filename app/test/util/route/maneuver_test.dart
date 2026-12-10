import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/route/maneuver.dart';

NavigateManeuver _m(int type, [int shapeIndex = 0]) => NavigateManeuver(
  instruction: 'm$type',
  length: 0,
  beginShapeIndex: shapeIndex,
  type: type,
);

/// A first maneuver plus [middle] types plus a final destination.
List<NavigateManeuver> _route(
  List<int> middle, {
  int first = 1,
  int last = 4,
}) => [_m(first), for (final t in middle) _m(t), _m(last)];

void main() {
  group('isManeuverAction', () {
    test('turns, forks and untyped maneuvers in the middle are actions', () {
      for (final type in [0, 10, 15, 22, 26]) {
        final maneuvers = _route([type]);
        expect(isManeuverAction(maneuvers, 1), isTrue, reason: 'type $type');
      }
    });

    test('straight-on and mid-route starts are not actions', () {
      for (final type in [1, 2, 3, 7, 8]) {
        final maneuvers = _route([type]);
        expect(isManeuverAction(maneuvers, 1), isFalse, reason: 'type $type');
      }
    });

    test('a destination before the end is not an action', () {
      for (final type in [4, 5, 6]) {
        final maneuvers = _route([type]);
        expect(isManeuverAction(maneuvers, 1), isFalse, reason: 'type $type');
      }
    });

    test('the first maneuver is never an action unless it is the only one', () {
      for (final type in [0, 10, 15, 22]) {
        expect(isManeuverAction(_route([], first: type), 0), isFalse);
      }
      expect(isManeuverAction([_m(8)], 0), isTrue);
    });

    test('the last maneuver is always an action', () {
      for (final type in [0, 7, 8, 4]) {
        final maneuvers = _route([15], last: type);
        expect(isManeuverAction(maneuvers, 2), isTrue, reason: 'type $type');
      }
    });
  });

  group('nextActionIndexFrom', () {
    test('returns the given index when it is an action', () {
      final maneuvers = _route([15, 10]);
      expect(nextActionIndexFrom(maneuvers, 1), 1);
      expect(nextActionIndexFrom(maneuvers, 2), 2);
    });

    test('skips several non-actions in a row', () {
      final maneuvers = _route([8, 7, 8, 10]);
      expect(nextActionIndexFrom(maneuvers, 1), 4);
      expect(nextActionIndexFrom(maneuvers, 0), 4);
    });

    test('returns the last index when nothing else is left', () {
      final maneuvers = _route([8, 7]);
      expect(nextActionIndexFrom(maneuvers, 1), maneuvers.length - 1);
      expect(nextActionIndexFrom(maneuvers, 99), maneuvers.length - 1);
    });

    test('returns 0 for an empty list', () {
      expect(nextActionIndexFrom(const [], 0), 0);
      expect(nextActionIndexFrom(const [], 3), 0);
    });
  });

  group('maneuverIcon', () {
    test('the last maneuver is a flag whatever its type', () {
      for (final type in [0, 8, 15, 28]) {
        final maneuvers = _route([10], last: type);
        expect(maneuverIcon(maneuvers, 2), Icons.flag, reason: 'type $type');
      }
    });

    test('other maneuvers use the icon of their type', () {
      final maneuvers = _route([15, 10, 22, 28]);
      expect(maneuverIcon(maneuvers, 1), Icons.turn_left);
      expect(maneuverIcon(maneuvers, 2), Icons.turn_right);
      expect(maneuverIcon(maneuvers, 3), Icons.straight);
      expect(maneuverIcon(maneuvers, 4), Icons.directions_boat);
    });

    test('an untyped maneuver gets the navigation arrow', () {
      expect(maneuverIcon(_route([0]), 1), Icons.navigation);
    });
  });
}
