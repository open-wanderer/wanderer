import 'package:flutter/material.dart';
import 'package:maplibre/maplibre.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/i18n/app_localizations_en.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/language_tag.dart';

/// How much of the route before a turn decides the direction it is approached
/// from. Averaging over some metres keeps closely spaced shape points from
/// making the direction jump.
const double _kApproachWindowMeters = 10.0;

/// Route length that must be covered before the approach may stop at the
/// previous maneuver.
const double _kApproachMinMeters = 3.0;

/// Shorter than this there is no direction to speak of.
const double _kApproachMinSpanMeters = 1.0;

/// Maps a Valhalla maneuver type (0–38) to the closest Material icon.
/// https://valhalla.github.io/valhalla/api/turn-by-turn/api-reference/#maneuver-types
IconData iconForManeuverType(int type) => switch (type) {
  1 || 2 || 3 => Icons.navigation, // start / start-right / start-left
  4 || 5 || 6 => Icons.flag, // destination
  7 || 8 => Icons.straight, // becomes / continue
  9 => Icons.turn_slight_right,
  10 => Icons.turn_right,
  11 => Icons.turn_sharp_right,
  12 => Icons.u_turn_right,
  13 => Icons.u_turn_left,
  14 => Icons.turn_sharp_left,
  15 => Icons.turn_left,
  16 => Icons.turn_slight_left,
  17 || 22 => Icons.straight, // ramp straight / stay straight
  18 ||
  20 ||
  23 => Icons.turn_slight_right, // ramp-right / exit-right / stay-right
  19 || 21 || 24 => Icons.turn_slight_left, // ramp-left / exit-left / stay-left
  26 || 27 => Icons.roundabout_right, // roundabout enter / exit
  28 || 29 => Icons.directions_boat, // ferry
  37 => Icons.turn_slight_right, // merge right
  38 => Icons.turn_slight_left, // merge left
  _ => Icons.navigation,
};

/// The text of [maneuver] in [language], or null if there is none.
///
/// That is the server's sentence if the response is in [language], which also
/// names the street, and else the app's own words. [localizations] can only
/// supply those in the app's language and in English.
String? maneuverTextIn(
  String language,
  NavigateManeuver maneuver, {
  required String responseLanguage,
  required AppLocalizations localizations,
}) {
  if (sameLanguage(language, responseLanguage)) return maneuver.instruction;
  final english = _textForManeuverType(maneuver.type, _english);
  if (sameLanguage(language, 'en')) return english;
  if (!sameLanguage(language, localizations.localeName)) return null;
  final text = _textForManeuverType(maneuver.type, localizations);
  // An untranslated text comes back in English.
  return text == english ? null : text;
}

/// What to do at [maneuver], as the banner and the notification word it: in the
/// language of [localizations], else in English. The server's sentence in a
/// third language is kept only for a maneuver the app has no words for.
String maneuverText(
  NavigateManeuver maneuver,
  AppLocalizations localizations, {
  required String responseLanguage,
}) {
  String? textIn(String language) => maneuverTextIn(
    language,
    maneuver,
    responseLanguage: responseLanguage,
    localizations: localizations,
  );
  return textIn(localizations.localeName) ??
      textIn('en') ??
      maneuver.instruction;
}

final _english = AppLocalizationsEn();

/// Covers the types that have an icon, see [iconForManeuverType].
String? _textForManeuverType(int type, AppLocalizations l) => switch (type) {
  1 || 2 || 3 => l.maneuver_start,
  4 || 5 || 6 => l.destination,
  7 || 8 || 17 || 22 => l.maneuver_straight,
  9 => l.maneuver_slight_right,
  10 => l.maneuver_right,
  11 => l.maneuver_sharp_right,
  12 || 13 => l.maneuver_u_turn,
  14 => l.maneuver_sharp_left,
  15 => l.maneuver_left,
  16 => l.maneuver_slight_left,
  18 => l.maneuver_ramp_right,
  19 => l.maneuver_ramp_left,
  20 => l.maneuver_exit_right,
  21 => l.maneuver_exit_left,
  23 => l.maneuver_keep_right,
  24 => l.maneuver_keep_left,
  26 => l.maneuver_enter_roundabout,
  27 => l.maneuver_exit_roundabout,
  28 => l.maneuver_ferry,
  29 => l.maneuver_leave_ferry,
  37 => l.maneuver_merge_right,
  38 => l.maneuver_merge_left,
  _ => null,
};

/// Whether the maneuver at [index] is something the user has to act on.
///
/// Continuing straight (`becomes`, `continue`) and the start types are not,
/// and neither is a destination before the end, which only older cached
/// responses contain. The first maneuver is the start of the route, whatever
/// its type: a response cached before the server kept the type has 0 there.
/// The last maneuver is always the arrival.
bool isManeuverAction(List<NavigateManeuver> maneuvers, int index) {
  if (index >= maneuvers.length - 1) return true;
  if (index <= 0) return false;
  return switch (maneuvers[index].type) {
    1 || 2 || 3 || 4 || 5 || 6 || 7 || 8 => false,
    _ => true,
  };
}

/// The first maneuver at or after [from] the user has to act on, or the last
/// maneuver when none is left. 0 for an empty list.
int nextActionIndexFrom(List<NavigateManeuver> maneuvers, int from) {
  if (maneuvers.isEmpty) return 0;
  final last = maneuvers.length - 1;
  for (var i = from < 0 ? 0 : from; i < last; i++) {
    if (isManeuverAction(maneuvers, i)) return i;
  }
  return last;
}

/// The icon shown for the maneuver at [index]: a flag for the last one,
/// because that is where the route ends.
IconData maneuverIcon(List<NavigateManeuver> maneuvers, int index) {
  if (maneuvers.isEmpty || index < 0 || index >= maneuvers.length) {
    return Icons.navigation;
  }
  if (index == maneuvers.length - 1) return Icons.flag;
  return iconForManeuverType(maneuvers[index].type);
}

/// The direction, in degrees clockwise from north, in which the route runs into
/// the shape point [index].
///
/// Measured from the point [_kApproachWindowMeters] of route before it. Once at
/// least [_kApproachMinMeters] are covered, the walk back stops at [legStart],
/// so a turn right before this one does not tilt the result. Null when there is
/// no direction to give: the start of the route, or only repeated points.
double? approachBearing(List<Geographic> shape, int index, {int legStart = 0}) {
  if (shape.isEmpty || index <= 0 || index >= shape.length) return null;
  final target = shape[index];

  var from = target;
  var covered = 0.0;
  for (var i = index; i > 0; i--) {
    if (i <= legStart && covered >= _kApproachMinMeters) break;
    final near = shape[i];
    final far = shape[i - 1];
    final length = SphericalGreatCircle(far).distanceTo(near);
    if (covered + length >= _kApproachWindowMeters) {
      final t = (_kApproachWindowMeters - covered) / length;
      from = Geographic(
        lat: near.lat + (far.lat - near.lat) * t,
        lon: near.lon + (far.lon - near.lon) * t,
      );
      covered = _kApproachWindowMeters;
      break;
    }
    covered += length;
    from = far;
  }

  if (SphericalGreatCircle(from).distanceTo(target) < _kApproachMinSpanMeters) {
    return null;
  }
  return SphericalGreatCircle(from).initialBearingTo(target);
}

/// What the map shows for the maneuver at [index]: where, with which icon, and
/// at which angle. [bearing] is null for icons that have no direction (the
/// destination flag and the ferry) and when the route gives none.
typedef NextActionBadge = ({Geographic point, IconData icon, double? bearing});

/// The badge for the maneuver at [index], or null when the response has no
/// maneuvers or no shape.
NextActionBadge? nextActionBadge(NavigateResponse response, int index) {
  final maneuvers = response.maneuvers;
  final shape = response.shapeAsGeographic;
  if (maneuvers.isEmpty || shape.isEmpty) return null;

  final safeIndex = index.clamp(0, maneuvers.length - 1);
  int shapeIndexOf(int maneuver) =>
      maneuvers[maneuver].beginShapeIndex.clamp(0, shape.length - 1);

  final shapeIndex = shapeIndexOf(safeIndex);
  final icon = maneuverIcon(maneuvers, safeIndex);
  final upright = icon == Icons.flag || icon == Icons.directions_boat;
  return (
    point: shape[shapeIndex],
    icon: icon,
    bearing: upright
        ? null
        : approachBearing(
            shape,
            shapeIndex,
            legStart: safeIndex > 0 ? shapeIndexOf(safeIndex - 1) : 0,
          ),
  );
}
