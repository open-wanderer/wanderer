import 'package:flutter/material.dart';
import 'package:wanderer/models/navigate_response.dart';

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
