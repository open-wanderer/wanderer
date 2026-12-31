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

typedef StatisticsTotals = ({int count, double distance, double elevationGain});

/// Adds up the same values as the web's statistics page; a missing one is 0.
StatisticsTotals statisticsTotals(List<StatisticsActivity> activities) {
  var distance = 0.0;
  var elevationGain = 0.0;
  for (final a in activities) {
    distance += a.distance ?? 0;
    elevationGain += a.elevationGain ?? 0;
  }
  return (
    count: activities.length,
    distance: distance,
    elevationGain: elevationGain,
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
