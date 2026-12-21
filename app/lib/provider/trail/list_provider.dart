import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/provider/api_provider.dart';

part 'list_provider.g.dart';

/// Loads the list [id] with its author, trails and shares. [showBlocked] is
/// the actor id of a blocked author whose list the viewer asked to see.
Future<WandererList> fetchList(
  Dio api,
  String id, {
  String? showBlocked,
}) async {
  final response = await api.get(
    "/list/$id",
    queryParameters: {
      "expand":
          "author,trails,trails.author,trails.category,trails.tags,list_share_via_list.actor",
      'show_blocked': ?showBlocked,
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
  FutureOr<WandererList> build(String id) async {
    return fetchList(ref.watch(apiProvider), id);
  }
}
