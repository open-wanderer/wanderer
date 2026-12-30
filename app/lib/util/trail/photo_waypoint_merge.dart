import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/models/waypoint.dart';

/// Decides which waypoint a photo taken on the way belongs to.
///
/// The same rule as `clusterWaypointPhotos` in
/// `db/routes/waypoint_cluster.go`, for photos that arrive one at a time and
/// without a connection. Keep the two in step.
class PhotoWaypointMerge {
  const PhotoWaypointMerge({
    this.enabled = true,
    this.radiusMeters = defaultRadiusMeters,
  });

  /// Reads the `settings` of a category. What is missing or unusable keeps its
  /// default.
  factory PhotoWaypointMerge.fromCategorySettings(
    Map<String, dynamic>? settings,
  ) {
    final enabled = settings?['wp_merge_enabled'];
    final radius = settings?['wp_merge_radius'];
    return PhotoWaypointMerge(
      enabled: enabled is bool ? enabled : true,
      radiusMeters: radius is num && radius >= 0
          ? radius.toDouble()
          : defaultRadiusMeters,
    );
  }

  static const defaultRadiusMeters = 50.0;

  /// Photos further apart in time likely come from two passes over the same
  /// stretch of trail.
  static const maxTimeGap = Duration(minutes: 15);

  /// What the server accepts for one waypoint.
  static const maxPhotos = 99;

  final bool enabled;
  final double radiusMeters;

  /// The first of [waypoints] a photo taken at [position] and [time] joins, or
  /// null when it needs a waypoint of its own.
  ///
  /// `created` and `updated` of a waypoint are the times of its first and its
  /// latest photo, see [addPhoto].
  Waypoint? match(
    List<Waypoint> waypoints, {
    required ml.Geographic position,
    required DateTime time,
  }) {
    if (!enabled) return null;
    final from = ml.SphericalGreatCircle(position);
    for (final wp in waypoints) {
      if (wp.localPhotos.length < maxPhotos &&
          from.distanceTo(ml.Geographic(lat: wp.lat, lon: wp.lon)) <=
              radiusMeters &&
          !time.isBefore(wp.created.subtract(maxTimeGap)) &&
          !time.isAfter(wp.updated.add(maxTimeGap))) {
        return wp;
      }
    }
    return null;
  }
}

/// [waypoint] with one more photo, moved to the mean position of its photos.
/// [localPhotos] are all its photos, the new one included.
Waypoint addPhoto(
  Waypoint waypoint, {
  required List<String> localPhotos,
  required ml.Geographic position,
  required double distanceFromStart,
  required DateTime time,
}) {
  final count = waypoint.localPhotos.length;
  double mean(double before, double added) =>
      (before * count + added) / (count + 1);
  return waypoint.copyWith(
    lat: mean(waypoint.lat, position.lat),
    lon: mean(waypoint.lon, position.lon),
    distanceFromStart: mean(
      waypoint.distanceFromStart ?? distanceFromStart,
      distanceFromStart,
    ),
    icon: photoWaypointIcon(count + 1),
    localPhotos: localPhotos,
    updated: time,
  );
}

/// The same icons as "From photos" in the web trail editor.
FaIconData photoWaypointIcon(int photos) =>
    photos > 1 ? FontAwesomeIcons.images : FontAwesomeIcons.image;
