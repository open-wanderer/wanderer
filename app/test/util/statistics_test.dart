import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/provider/profile/statistics_provider.dart';
import 'package:wanderer/util/statistics.dart';

Map<String, dynamic> _summitLog(
  String id,
  String date, {
  Object? distance = 1000,
  Object? elevationGain = 100,
  Object? duration = 3600,
  String category = 'hiking',
}) => {
  'id': id,
  'date': date,
  'distance': distance,
  'elevation_gain': elevationGain,
  'duration': duration,
  'source': 'summit_log',
  'created': '2025-01-01 10:00:00.000Z',
  'updated': '2025-01-01 10:00:00.000Z',
  'expand': {
    'trail': {
      'id': 'trail-$id',
      'name': 'Trail $id',
      'category': category,
      'photos': ['first.jpg', 'second.jpg'],
      'thumbnail': 1,
    },
  },
};

/// As the server sends it: no `updated`, and the trail always expanded.
Map<String, dynamic> _completedTrail(String id, String date) => {
  'id': id,
  'date': date,
  'photos': <dynamic>[],
  'distance': 2500.5,
  'elevation_gain': 320,
  'trail': id,
  'source': 'completed_trail',
  'expand': {
    'trail': {'id': id, 'name': 'Completed $id', 'category': 'biking'},
  },
};

void main() {
  group('parsing', () {
    test('reads summit logs and completed trails, newest first', () {
      final activities = parseStatisticsActivities([
        _summitLog('a', '2025-03-01 00:00:00.000Z'),
        _completedTrail('b', '2025-06-01 00:00:00.000Z'),
      ]);

      expect(activities.map((a) => a.id), ['b', 'a']);
      expect(activities.first.trail?.id, 'b');
      expect(activities.first.trail?.name, 'Completed b');
      expect(activities.first.trail?.photos, isEmpty);
      expect(activities.last.trail?.id, 'trail-a');
      expect(activities.last.trail?.photos, ['first.jpg', 'second.jpg']);
      expect(activities.last.trail?.thumbnail, 1);
    });

    test('keeps an entry whose trail or source is missing', () {
      final log = _summitLog('a', '2025-03-01 00:00:00.000Z')
        ..remove('expand')
        ..remove('source');
      final activity = parseStatisticsActivities([log]).single;

      expect(activity.trail, isNull);
      expect(activity.distance, 1000);
    });

    test('leaves out an entry without a date', () {
      expect(parseStatisticsActivities([_summitLog('a', '')]), isEmpty);
    });

    test('takes the day from the UTC date in every time zone', () {
      final days = parseStatisticsActivities([
        _summitLog('first', '2025-01-01 00:00:00.000Z'),
        _summitLog('last', '2024-12-31 23:59:59.000Z'),
      ]).map((a) => a.day);

      expect(days, [DateTime.utc(2025), DateTime.utc(2024, 12, 31)]);
    });
  });

  group('totals and filters', () {
    final activities = parseStatisticsActivities([
      _summitLog('new-year', '2025-01-01 00:00:00.000Z'),
      _summitLog('new-years-eve', '2024-12-31 23:30:00.000Z'),
      _summitLog(
        'no-values',
        '2024-12-01 00:00:00.000Z',
        distance: null,
        elevationGain: null,
      ),
      _completedTrail('completed', '2024-05-20 00:00:00.000Z'),
    ]);

    test('adds up both kinds, with a missing value as 0', () {
      final totals = statisticsTotals(filterStatistics(activities, year: 2024));

      expect(totals.count, 3);
      expect(totals.distance, 3500.5);
      expect(totals.elevationGain, 420);
    });

    test('filters by year and category', () {
      Iterable<String> ids({int? year, String? categoryId}) => filterStatistics(
        activities,
        year: year,
        categoryId: categoryId,
      ).map((a) => a.id);

      expect(ids(year: 2025), ['new-year']);
      expect(ids(categoryId: 'biking'), ['completed']);
      expect(ids(year: 2025, categoryId: 'biking'), isEmpty);
      expect(ids(), hasLength(4));
    });

    test('groups by month, newest first', () {
      final months = groupByMonth(activities);

      expect(months.map((m) => m.month), [
        DateTime.utc(2025),
        DateTime.utc(2024, 12),
        DateTime.utc(2024, 5),
      ]);
      expect(months.map((m) => m.activities.length), [1, 2, 1]);
    });

    test('opens on this year, or on the latest with activities', () {
      expect(defaultStatisticsYear(activities, DateTime(2025, 6)), 2025);
      expect(defaultStatisticsYear(activities, DateTime(2027)), 2025);
      expect(defaultStatisticsYear(const [], DateTime(2027)), 2027);
    });

    test('offers the years with activities and this one', () {
      expect(statisticsYears(activities, DateTime(2027)), [2027, 2025, 2024]);
    });
  });

  group('charts', () {
    final activities = parseStatisticsActivities([
      _summitLog('new-year', '2022-01-01 00:00:00.000Z'),
      _summitLog('may-1', '2024-05-01 10:00:00.000Z', duration: 1800),
      _summitLog('may-2', '2024-05-31 23:59:00.000Z', category: 'biking'),
      _summitLog('silvester', '2024-12-31 23:59:00.000Z', category: ''),
      _summitLog('empty', '2024-12-30 10:00:00.000Z', duration: null),
    ]);

    void expectSum(Iterable<StatisticsTotals> parts, StatisticsTotals total) {
      for (final measure in StatisticsMeasure.values) {
        expect(
          parts.fold(0.0, (sum, part) => sum + measure.of(part)),
          measure.of(total),
          reason: measure.name,
        );
      }
    }

    test('a year has twelve months that add up to its totals', () {
      final year = filterStatistics(activities, year: 2024);
      final months = statisticsPeriods(year, year: 2024);

      expect(months, hasLength(12));
      expect(months.map((m) => m.totals.count), [
        0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 2, //
      ]);
      expect(months[4].totals.duration, 5400);
      expectSum(months.map((m) => m.totals), statisticsTotals(year));
    });

    test('all years include those without activities', () {
      final years = statisticsPeriods(activities, year: null);

      expect(years.map((y) => y.start.year), [2022, 2023, 2024]);
      expect(years.map((y) => y.totals.count), [1, 0, 4]);
      expectSum(years.map((y) => y.totals), statisticsTotals(activities));
      expect(statisticsPeriods(const [], year: null), isEmpty);
    });

    test('categories add up too, the largest first', () {
      final byCount = statisticsCategories(
        activities,
        StatisticsMeasure.activities,
      );
      expect(byCount.first.categoryId, 'hiking');
      expect(
        byCount.map((c) => c.categoryId),
        unorderedEquals(['hiking', 'biking', null]),
      );
      expectSum(byCount.map((c) => c.totals), statisticsTotals(activities));
    });
  });
}
