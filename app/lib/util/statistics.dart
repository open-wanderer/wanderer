import 'package:collection/collection.dart';
import 'package:wanderer/models/statistics_activity.dart';

/// The years to choose from, newest first: every year with an activity, and
/// the current one.
List<int> statisticsYears(List<StatisticsActivity> activities, DateTime now) =>
    ({
      now.year,
      for (final a in activities) a.day.year,
    }.toList()..sort()).reversed.toList();

/// The year to open on: this one, or the latest with activities if this one
/// has none yet.
int defaultStatisticsYear(List<StatisticsActivity> activities, DateTime now) {
  final years = {for (final a in activities) a.day.year};
  if (years.isEmpty || years.contains(now.year)) return now.year;
  return years.reduce((a, b) => a > b ? a : b);
}

/// The activities of [year] and [categoryId]; null stands for all of them.
List<StatisticsActivity> filterStatistics(
  List<StatisticsActivity> activities, {
  int? year,
  String? categoryId,
}) => [
  for (final a in activities)
    if ((year == null || a.day.year == year) &&
        (categoryId == null || a.categoryId == categoryId))
      a,
];

typedef StatisticsTotals = ({
  int count,
  double distance,
  double elevationGain,

  /// In seconds.
  double duration,
});

/// Adds up the same values as the web's statistics page; a missing one is 0.
StatisticsTotals statisticsTotals(List<StatisticsActivity> activities) {
  var distance = 0.0;
  var elevationGain = 0.0;
  var duration = 0.0;
  for (final a in activities) {
    distance += a.distance ?? 0;
    elevationGain += a.elevationGain ?? 0;
    duration += a.duration ?? 0;
  }
  return (
    count: activities.length,
    distance: distance,
    elevationGain: elevationGain,
    duration: duration,
  );
}

typedef StatisticsMonth = ({
  DateTime month,
  List<StatisticsActivity> activities,
});

/// Groups [activities], which are sorted by day, by month in the same order.
List<StatisticsMonth> groupByMonth(List<StatisticsActivity> activities) {
  final months = <StatisticsMonth>[];
  for (final a in activities) {
    final month = DateTime.utc(a.day.year, a.day.month);
    if (months.isEmpty || months.last.month != month) {
      months.add((month: month, activities: []));
    }
    months.last.activities.add(a);
  }
  return months;
}

/// What a chart of the statistics shows.
enum StatisticsMeasure {
  activities,
  distance,
  elevationGain,
  duration;

  double of(StatisticsTotals totals) => switch (this) {
    activities => totals.count.toDouble(),
    distance => totals.distance,
    elevationGain => totals.elevationGain,
    duration => totals.duration,
  };
}

/// The totals of a month, or of a year.
typedef StatisticsPeriod = ({DateTime start, StatisticsTotals totals});

/// The twelve months of [year], to which all [activities] belong. With all
/// years, null, one entry per year from the first to the last with activities.
List<StatisticsPeriod> statisticsPeriods(
  List<StatisticsActivity> activities, {
  required int? year,
}) {
  if (year != null) {
    final months = groupBy(activities, (a) => a.day.month);
    return [
      for (var month = 1; month <= 12; month++)
        (
          start: DateTime.utc(year, month),
          totals: statisticsTotals(months[month] ?? const []),
        ),
    ];
  }
  if (activities.isEmpty) return const [];
  final years = groupBy(activities, (a) => a.day.year);
  return [
    for (var y = years.keys.min; y <= years.keys.max; y++)
      (start: DateTime.utc(y), totals: statisticsTotals(years[y] ?? const [])),
  ];
}

typedef StatisticsCategory = ({String? categoryId, StatisticsTotals totals});

/// The totals of every category, the largest by [measure] first. Activities
/// whose category is unknown are under null.
List<StatisticsCategory> statisticsCategories(
  List<StatisticsActivity> activities,
  StatisticsMeasure measure,
) => [
  for (final MapEntry(:key, :value) in groupBy(
    activities,
    (a) => a.categoryId?.isEmpty ?? true ? null : a.categoryId,
  ).entries)
    (categoryId: key, totals: statisticsTotals(value)),
]..sort((a, b) => measure.of(b.totals).compareTo(measure.of(a.totals)));
