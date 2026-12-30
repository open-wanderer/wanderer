import 'dart:convert';

import 'package:wanderer/models/waypoint.dart';

/// Encodes the waypoints added during a recording or navigation session for
/// `ActiveNavigationEntity.waypointsJson`.
///
/// `Waypoint.toJson` feeds the server and leaves the device-local fields out,
/// so `localKey` and `localPhotos` are added here.
String encodeSessionWaypoints(List<Waypoint> waypoints) => jsonEncode([
  for (final wp in waypoints)
    {...wp.toJson(), 'localKey': wp.localKey, 'localPhotos': wp.localPhotos},
]);

/// Reverses [encodeSessionWaypoints]. An entry that cannot be read is skipped,
/// so it never keeps a session from resuming.
List<Waypoint> decodeSessionWaypoints(String? json) {
  if (json == null || json.isEmpty) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } catch (_) {
    return const [];
  }
  if (decoded is! List) return const [];

  final waypoints = <Waypoint>[];
  for (final entry in decoded) {
    try {
      final map = entry as Map<String, dynamic>;
      waypoints.add(
        Waypoint.fromJson(map).copyWith(
          localKey: map['localKey'] as String?,
          localPhotos: List<String>.from(map['localPhotos'] as List),
        ),
      );
    } catch (_) {
      continue;
    }
  }
  return waypoints;
}
