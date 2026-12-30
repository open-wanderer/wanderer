import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/provider/api_provider.dart';

part 'list_provider.g.dart';

/// Fetches list [id] with its author, trails and shares.
Future<WandererList> fetchList(Dio api, String id) async {
  final response = await api.get(
    "/list/$id",
    queryParameters: {
      "expand": "author,trails,trails.author,trails.category,trails.tags,list_share_via_list.actor",
    },
  );

  if (response.data == null) {
    throw Exception("No list data received from server");
  }

  return WandererList.fromJson(response.data);
}

@riverpod
class ListNotifier extends _$ListNotifier {
  @override
  FutureOr<WandererList> build(String id) =>
      fetchList(ref.watch(apiProvider), id);
}
