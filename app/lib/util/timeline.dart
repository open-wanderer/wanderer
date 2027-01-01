import 'package:wanderer/models/feed_item.dart';

/// A row of the profile timeline: the heading of a day or a post below it.
sealed class TimelineRow {
  const TimelineRow();
}

class TimelineDay extends TimelineRow {
  /// Midnight of the day, in the device's time zone.
  final DateTime day;
  const TimelineDay(this.day);
}

class TimelinePost extends TimelineRow {
  final FeedItem item;
  const TimelinePost(this.item);
}

/// When a feed item was posted, in the device's time zone. Null when the
/// server's value is not a date.
DateTime? postedAt(FeedItem item) => DateTime.tryParse(item.created)?.toLocal();

/// [items] in their order, with a heading wherever the day changes.
List<TimelineRow> timelineRows(List<FeedItem> items) {
  final rows = <TimelineRow>[];
  DateTime? current;
  for (final item in items) {
    final posted = postedAt(item);
    if (posted != null) {
      final day = DateTime(posted.year, posted.month, posted.day);
      if (day != current) {
        rows.add(TimelineDay(day));
        current = day;
      }
    }
    rows.add(TimelinePost(item));
  }
  return rows;
}

final _videoRegex = RegExp(r'\.(mp4|webm|ogg|mov)$', caseSensitive: false);

/// Whether the photo or file name [name] is a video. The app can't play them,
/// and there are no thumbnails of them.
bool isVideoFile(String name) => _videoRegex.hasMatch(name);

/// The photos of a post with the chosen [cover] first and the others in their
/// order. Videos are left out, as the app has no player for them.
List<String> coverFirst(List<String> photos, int cover) {
  final ordered = [
    if (cover > 0 && cover < photos.length) photos[cover],
    for (final (i, photo) in photos.indexed)
      if (i != cover || cover <= 0) photo,
  ];
  return ordered.where((photo) => !isVideoFile(photo)).toList();
}
