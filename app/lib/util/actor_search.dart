import 'package:dio/dio.dart';
import 'package:wanderer/models/global_search_models.dart';

/// Finds people by name or full handle (`user@domain`). The server returns at
/// most three.
Future<List<ActorSearchResult>> searchActors(
  Dio api,
  String query, {
  bool includeSelf = true,
}) async {
  final response = await api.get(
    '/search/actor',
    queryParameters: {'q': query, if (!includeSelf) 'includeSelf': false},
  );
  return ((response.data['hits'] as List<dynamic>?) ?? [])
      .map((e) => ActorSearchResult.fromJson(e as Map<String, dynamic>))
      .toList();
}
