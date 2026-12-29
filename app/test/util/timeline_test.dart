import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/feed_item.dart';
import 'package:wanderer/util/relative_time.dart';
import 'package:wanderer/util/timeline.dart';

FeedItem _item(String id, String created) =>
    (FeedItem.mock() as FeedItemTrail).copyWith(id: id, created: created);

/// [date] as the server sends it, in UTC.
String _utc(DateTime date) => date.toUtc().toIso8601String();

void main() {
  group('timelineRows', () {
    test('adds a heading wherever the local day changes', () {
      final rows = timelineRows([
        _item('a', _utc(DateTime(2026, 3, 2, 23, 30))),
        _item('b', _utc(DateTime(2026, 3, 2, 0, 10))),
        _item('c', _utc(DateTime(2026, 3, 1, 23, 50))),
      ]);

      expect(
        rows.map(
          (row) => switch (row) {
            TimelineDay(:final day) => '${day.month}/${day.day}',
            TimelinePost(:final item) => item.id,
          },
        ),
        ['3/2', 'a', 'b', '3/1', 'c'],
      );
    });

    test('keeps a post without a readable date', () {
      final rows = timelineRows([_item('a', '')]);
      expect(rows.single, isA<TimelinePost>());
    });
  });

  group('coverFirst', () {
    test('moves the chosen cover to the front', () {
      expect(coverFirst(['a', 'b', 'c'], 2), ['c', 'a', 'b']);
    });

    test('keeps the order for the first photo or an invalid cover', () {
      expect(coverFirst(['a', 'b'], 0), ['a', 'b']);
      expect(coverFirst(['a', 'b'], 5), ['a', 'b']);
      expect(coverFirst(['a', 'b'], -1), ['a', 'b']);
      expect(coverFirst([], 0), isEmpty);
    });

    test('leaves out videos', () {
      expect(coverFirst(['a.MP4', 'b.jpg'], 0), ['b.jpg']);
    });
  });

  test('formatTimeAgo speaks the app language and falls back to English', () {
    final date = DateTime.now().subtract(const Duration(hours: 3));
    expect(formatTimeAgo(date, const Locale('en')), '3 hours ago');
    expect(formatTimeAgo(date, const Locale('de')), 'vor 3 Stunden');
    expect(formatTimeAgo(date, const Locale('eu')), '3 hours ago');
  });
}
