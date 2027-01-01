import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/i18n/app_localizations_en.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/route/maneuver.dart';

NavigateManeuver _m(int type, [int shapeIndex = 0]) => NavigateManeuver(
  instruction: 'm$type',
  length: 0,
  beginShapeIndex: shapeIndex,
  type: type,
);

/// A language without texts of its own gets the English ones.
class _Untranslated extends AppLocalizationsEn {
  _Untranslated() : super('xx');
}

/// The same for a language Valhalla knows.
class _Copied extends AppLocalizationsEn {
  _Copied() : super('fr');
}

/// A first maneuver plus [middle] types plus a final destination.
List<NavigateManeuver> _route(
  List<int> middle, {
  int first = 1,
  int last = 4,
}) => [_m(first), for (final t in middle) _m(t), _m(last)];

void main() {
  group('maneuverText', () {
    String text(
      int type,
      AppLocalizations localizations, {
      String response = 'en',
    }) => maneuverText(
      _m(type),
      localizations,
      responseLanguage: response,
    );
    final german = lookupAppLocalizations(const Locale('de'));
    final english = lookupAppLocalizations(const Locale('en'));
    final norwegian = lookupAppLocalizations(const Locale('no'));

    NavigateManeuver turn(String instruction, [int type = 10]) =>
        NavigateManeuver(
          instruction: instruction,
          length: 0,
          beginShapeIndex: 0,
          type: type,
        );
    final inEnglish = turn('Turn right onto Hauptstraße.');
    final inGerman = turn('Rechts auf Hauptstraße abbiegen.');

    test('is the server\'s sentence in the app\'s language', () {
      for (var type = 0; type <= 40; type++) {
        expect(text(type, german, response: 'de-DE'), 'm$type');
      }
      expect(text(10, norwegian, response: 'nb-NO'), 'm10');
      expect(text(10, _Copied(), response: 'fr-FR'), 'm10');
    });

    test('is the app\'s words when the server\'s are English', () {
      String of(AppLocalizations l) =>
          maneuverText(inEnglish, l, responseLanguage: 'en');
      expect(of(german), 'Rechts abbiegen');
      expect(of(_Copied()), inEnglish.instruction);
      expect(of(english), inEnglish.instruction);
    });

    test('is English rather than a third language', () {
      String of(AppLocalizations l) =>
          maneuverText(inGerman, l, responseLanguage: 'de-DE');
      expect(of(english), 'Turn right');
      expect(of(_Copied()), 'Turn right');
    });

    test('is the server\'s sentence when there is nothing else to show', () {
      final untyped = turn('Rechts auf Hauptstraße abbiegen.', 0);
      expect(
        maneuverText(untyped, english, responseLanguage: 'de-DE'),
        untyped.instruction,
      );
    });

    test('is German for every type that has an icon', () {
      for (var type = 1; type <= 38; type++) {
        final hasIcon =
            type <= 8 || iconForManeuverType(type) != Icons.navigation;
        expect(
          text(type, german),
          hasIcon ? isNot('m$type') : 'm$type',
          reason: 'type $type',
        );
      }
      expect(text(10, german), 'Rechts abbiegen');
      expect(text(15, german), 'Links abbiegen');
      expect(text(26, german), 'In den Kreisverkehr einfahren');
    });

    test('names the same side as the icon', () {
      for (var type = 9; type <= 38; type++) {
        final icon = iconForManeuverType(type);
        // A turn around is the same either way.
        if (icon == Icons.u_turn_left || icon == Icons.u_turn_right) continue;
        final right = [
          Icons.turn_slight_right,
          Icons.turn_right,
          Icons.turn_sharp_right,
        ].contains(icon);
        final left = [
          Icons.turn_slight_left,
          Icons.turn_left,
          Icons.turn_sharp_left,
        ].contains(icon);
        final words = text(type, german).toLowerCase();
        expect(words.contains('rechts'), right, reason: 'type $type');
        expect(words.contains('links'), left, reason: 'type $type');
      }
    });

    test('stays as the server words it in English', () {
      for (var type = 0; type <= 40; type++) {
        expect(text(type, english), 'm$type');
      }
    });

    test('stays as it is for a type without words', () {
      for (final type in [0, 25, 30, 36, 99]) {
        expect(text(type, german), 'm$type');
      }
    });

    test('stays as it is in a language without a translation', () {
      expect(text(10, _Untranslated()), 'm10');
    });
  });

  group('maneuverTextIn', () {
    final german = lookupAppLocalizations(const Locale('de'));
    String? textIn(
      String language,
      int type, {
      String response = 'en',
      AppLocalizations? localizations,
    }) => maneuverTextIn(
      language,
      _m(type),
      responseLanguage: response,
      localizations: localizations ?? german,
    );

    test('takes the server\'s sentence in the language asked for', () {
      expect(textIn('en', 0), 'm0');
      expect(textIn('de', 0, response: 'de-DE'), 'm0');
    });

    test('takes the app\'s words otherwise', () {
      expect(textIn('de', 10), 'Rechts abbiegen');
      expect(textIn('en', 10, response: 'de-DE'), 'Turn right');
    });

    test('has nothing without words in that language', () {
      expect(textIn('de', 0), isNull);
      expect(textIn('en', 0, response: 'de-DE'), isNull);
      expect(textIn('fr', 10, localizations: _Copied()), isNull);
      // The localizations only know the app's language and English.
      expect(textIn('fr', 10), isNull);
    });
  });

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

  group('approachBearing', () {
    double diff(double a, double b) {
      final d = (a - b).abs() % 360;
      return d > 180 ? 360 - d : d;
    }

    test('follows the direction of travel', () {
      final north = [for (var i = 0; i <= 4; i++) _geo(i * 5.0, 0)];
      final east = [for (var i = 0; i <= 4; i++) _geo(0, i * 5.0)];
      final south = [for (var i = 0; i <= 4; i++) _geo(-i * 5.0, 0)];
      expect(diff(approachBearing(north, 4)!, 0), lessThan(2));
      expect(diff(approachBearing(east, 4)!, 90), lessThan(2));
      expect(diff(approachBearing(south, 4)!, 180), lessThan(2));
    });

    test('walking south into a left turn approaches from the north', () {
      final shape = _southThenEast();
      expect(diff(approachBearing(shape, 12)!, 180), lessThan(2));
    });

    test('one long segment gives that segment bearing', () {
      final shape = [_geo(0, 0), _geo(0, 300)];
      expect(diff(approachBearing(shape, 1)!, 90), lessThan(2));
    });

    test('very short zigzag segments average out', () {
      final shape = [
        for (var i = 0; i < 20; i++) _geo(-0.5 * i, i.isEven ? 0.03 : -0.03),
      ];
      shape.add(
        _geo(
          shape.last.lat * _metersPerDegree,
          shape.last.lon * _metersPerDegree + 0.5,
        ),
      );
      expect(diff(approachBearing(shape, 20)!, 180), lessThan(10));
    });

    test('a repeated point at the turn changes nothing', () {
      final plain = [_geo(0, 0), _geo(-5, 0), _geo(-10, 0)];
      final repeated = [...plain, plain.last];
      final a = approachBearing(plain, 2)!;
      final b = approachBearing(repeated, 3)!;
      expect(b.isNaN, isFalse);
      expect(diff(a, b), lessThan(0.5));
    });

    test('a turn right before this one does not tilt the bearing', () {
      final shape = [
        for (var i = 0; i <= 30; i++) _geo(-10.0 * i, 0),
        _geo(-300, 5),
      ];
      expect(diff(approachBearing(shape, 31, legStart: 30)!, 90), lessThan(2));
    });

    test('is null with nothing before the turn', () {
      expect(approachBearing([_geo(0, 0), _geo(5, 0)], 0), isNull);
      expect(approachBearing([_geo(0, 0), _geo(0, 0), _geo(0, 0)], 2), isNull);
      expect(approachBearing(const [], 0), isNull);
    });
  });

  group('nextActionBadge', () {
    NavigateResponse response(List<NavigateManeuver> maneuvers) =>
        NavigateResponse(
          maneuvers: maneuvers,
          shape: [
            for (final p in _southThenEast()) [p.lat, p.lon],
          ],
        );

    test('a left turn after walking south points south', () {
      final r = response([_m(1, 0), _m(15, 12), _m(4, 17)]);
      final badge = nextActionBadge(r, 1)!;
      expect(badge.point, r.shapeAsGeographic[12]);
      expect(badge.icon, Icons.turn_left);
      expect((badge.bearing! - 180).abs(), lessThan(2));
    });

    test('the destination flag and a ferry have no direction', () {
      final r = response([_m(1, 0), _m(28, 12), _m(0, 17)]);
      expect(nextActionBadge(r, 1)!.icon, Icons.directions_boat);
      expect(nextActionBadge(r, 1)!.bearing, isNull);
      expect(nextActionBadge(r, 2)!.icon, Icons.flag);
      expect(nextActionBadge(r, 2)!.bearing, isNull);
    });

    test('a fork points along the route', () {
      final r = response([_m(1, 0), _m(22, 12), _m(4, 17)]);
      final badge = nextActionBadge(r, 1)!;
      expect(badge.icon, Icons.straight);
      expect(badge.bearing, isNotNull);
    });

    test('a shape index past the end is clamped', () {
      final r = response([_m(1, 0), _m(10, 999), _m(4, 999)]);
      expect(nextActionBadge(r, 1)!.point, r.shapeAsGeographic.last);
    });

    test('an empty shape or no maneuvers give nothing', () {
      expect(
        nextActionBadge(
          NavigateResponse(maneuvers: [_m(1), _m(4)], shape: const []),
          1,
        ),
        isNull,
      );
      expect(
        nextActionBadge(
          NavigateResponse(
            maneuvers: const [],
            shape: [
              [0, 0],
            ],
          ),
          0,
        ),
        isNull,
      );
    });
  });
}

/// Metres per degree on the sphere the route code measures on.
const _metersPerDegree = 6371008.8 * 3.141592653589793 / 180;

/// A point [north] / [east] metres from the origin, which sits on the equator
/// so a degree of longitude is as long as one of latitude.
Geographic _geo(double north, double east) =>
    Geographic(lat: north / _metersPerDegree, lon: east / _metersPerDegree);

/// 60 m south in 5 m steps (index 0-12), then 25 m east (index 13-17).
List<Geographic> _southThenEast() => [
  for (var i = 0; i <= 12; i++) _geo(-5.0 * i, 0),
  for (var j = 1; j <= 5; j++) _geo(-60, 5.0 * j),
];
