import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/trail/form_data.dart';

void main() {
  group('completed_at', () {
    Trail trail({
      bool completed = true,
      DateTime? date,
      double? movingDuration,
    }) => Trail(
      id: 'trail-1',
      name: 'Sample Trail',
      date: date,
      completed: completed,
      movingDuration: movingDuration,
      created: DateTime(2026),
      updated: DateTime(2026),
    );

    Future<String?> sent(
      Trail trail, {
      bool isCreate = true,
      bool newlyCompleted = false,
    }) async =>
        (await trail.toFormData(
              isCreate: isCreate,
              newlyCompleted: newlyCompleted,
            )).fields
            .where((field) => field.key == 'completed_at')
            .map((field) => field.value)
            .firstOrNull;

    test('a completed trail uploaded later keeps its own day', () async {
      expect(await sent(trail(date: DateTime(2020, 12, 31, 15))), '2020-12-31');
    });

    // Off UTC, one of the two is on another day in UTC. Run with TZ set to
    // cover both sides, e.g. TZ=America/New_York and TZ=Asia/Tokyo.
    test('the local day survives the UTC round trip of the database', () async {
      for (final date in [
        DateTime(2020, 12, 31, 23, 30),
        DateTime(2021, 1, 1, 0, 30),
        DateTime(2021),
      ]) {
        expect(
          await sent(trail(date: date.toUtc())),
          await sent(trail(date: date)),
          reason: '$date',
        );
      }
      expect(
        await sent(trail(date: DateTime(2020, 12, 31, 23, 30).toUtc())),
        '2020-12-31',
      );
    });

    test('a date without a time keeps its day in every time zone', () async {
      expect(await sent(trail(date: DateTime.utc(2021))), '2021-01-01');
    });

    test('is left out when not completed or without a date', () async {
      final date = DateTime(2020, 6, 1);
      expect(await sent(trail(completed: false, date: date)), isNull);
      expect(await sent(trail()), isNull);
    });

    test('an edit never replaces the date the server has', () async {
      final recording = trail(date: DateTime(2020, 6, 1), movingDuration: 3600);
      expect(await sent(recording, isCreate: false), isNull);
    });

    test('marking an older recording as completed uses its day', () async {
      final date = DateTime(2020, 6, 1);
      expect(
        await sent(
          trail(date: date, movingDuration: 3600),
          isCreate: false,
          newlyCompleted: true,
        ),
        '2020-06-01',
      );
      // A planned route was walked later than it was planned.
      expect(
        await sent(trail(date: date), isCreate: false, newlyCompleted: true),
        isNull,
      );
    });
  });
}
