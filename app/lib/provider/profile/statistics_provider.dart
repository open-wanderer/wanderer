import 'package:collection/collection.dart';
import 'package:maplibre/maplibre.dart' show Geographic;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/statistics_activity.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/util/statistics_map.dart';

part 'statistics_provider.g.dart';

/// Retrying is up to the user: the response can be large.
Duration? _noRetry(int retryCount, Object error) => null;

/// Every activity of the signed-in user, newest first.
///
/// Fetched once for all years: the screen needs to know which years there are,
/// and changing a filter then needs no request.
@Riverpod(retry: _noRetry)
Future<List<StatisticsActivity>> statisticsActivities(Ref ref) async {
  final username = await ref.watch(
    authProvider.selectAsync((user) => user?.preferredUsername),
  );
  if (username == null) return const [];

  final response = await ref
      .watch(apiProvider)
      .get(
        '/profile/@$username/stats',
        queryParameters: {'expand': 'trail', 'sort': '-date'},
      );
  final data = response.data;
  if (data is! List) {
    throw Exception('Unexpected response from the statistics endpoint');
  }
  return parseStatisticsActivities(data);
}

/// The routes of all activities by trail id, without the trails that have none.
@riverpod
Map<String, List<Geographic>> statisticsRoutes(Ref ref) =>
    decodeRoutes(ref.watch(statisticsActivitiesProvider).value ?? const []);

/// The activities of a response, newest first.
List<StatisticsActivity> parseStatisticsActivities(List<dynamic> json) {
  final activities = json
      .cast<Map<String, dynamic>>()
      .map(StatisticsActivity.fromJson)
      .nonNulls
      .toList();
  // Stable, so that activities of one day keep the order of the server.
  mergeSort(activities, compare: (a, b) => b.day.compareTo(a.day));
  return activities;
}
