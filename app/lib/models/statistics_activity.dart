import 'package:wanderer/models/feed_item.dart';

/// One entry of the statistics: a summit log, or a trail marked as completed
/// that its owner has no summit log for.
///
/// Not a [SummitLog]: the server sends completed trails in the same list, and
/// those come without `updated`.
class StatisticsActivity {
  final String id;

  /// The day it counts on, as midnight UTC. The server filters by the UTC day,
  /// so this must not be converted to local time.
  final DateTime day;

  /// Null when the user can no longer see the trail.
  final ListPreviewTrail? trail;
  final String? categoryId;

  /// The trail's route, encoded; null without one.
  final String? polyline;

  final double? distance;
  final double? elevationGain;

  /// In seconds, with breaks, as in the web's statistics.
  final double? duration;

  const StatisticsActivity({
    required this.id,
    required this.day,
    this.trail,
    this.categoryId,
    this.polyline,
    this.distance,
    this.elevationGain,
    this.duration,
  });

  /// Null for an entry without a usable date: it belongs to no year or month.
  static StatisticsActivity? fromJson(Map<String, dynamic> json) {
    final date = DateTime.tryParse(json['date'] as String? ?? '')?.toUtc();
    if (date == null) return null;

    final expand = json['expand'];
    final trail = expand is Map ? expand['trail'] : null;

    return StatisticsActivity(
      id: json['id'] as String,
      day: DateTime.utc(date.year, date.month, date.day),
      trail: trail is Map<String, dynamic>
          ? ListPreviewTrail.fromJson(trail)
          : null,
      categoryId: trail is Map ? trail['category'] as String? : null,
      polyline: trail is Map ? trail['polyline'] as String? : null,
      distance: (json['distance'] as num?)?.toDouble(),
      elevationGain: (json['elevation_gain'] as num?)?.toDouble(),
      duration: (json['duration'] as num?)?.toDouble(),
    );
  }
}
