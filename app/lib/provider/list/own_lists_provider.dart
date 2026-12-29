import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/list/list_save_provider.dart';

part 'own_lists_provider.g.dart';

/// Every list the user wrote, by name, with the ids of its trails.
///
/// Read from the database rather than the search index, which lags behind and
/// does not know the trails.
@riverpod
class OwnLists extends _$OwnLists {
  @override
  Future<List<WandererList>> build() async {
    final api = ref.watch(apiProvider);
    final actorId = await ref.watch(
      authProvider.selectAsync((user) => user?.actorId),
    );
    if (actorId == null) return const [];

    final response = await api.get(
      '/list',
      queryParameters: {
        'filter': 'author="$actorId"',
        'sort': 'name',
        'perPage': -1,
      },
    );
    final List<dynamic> items = response.data['items'] ?? const [];
    return [for (final item in items) WandererList.fromJson(item)];
  }

  /// Adds [trailId] to the list [id] or takes it out. Throws when the server
  /// refuses the change.
  Future<void> setTrail(
    String id,
    String trailId, {
    required bool included,
  }) async {
    final saved = await ref
        .read(listSaveProvider.notifier)
        .setTrail(id, trailId, included: included);
    if (!ref.mounted) return;
    final lists = state.value;
    if (lists == null) return;
    state = AsyncData([for (final list in lists) list.id == id ? saved : list]);
  }
}
