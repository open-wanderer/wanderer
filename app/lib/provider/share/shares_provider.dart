import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/models/object_share.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';
import 'package:wanderer/util/share/trail_access.dart';

part 'shares_provider.g.dart';

/// The list was shared, but some of the private trails in it were not.
class ListTrailsNotShared implements Exception {
  final Object cause;

  const ListTrailsNotShared(this.cause);

  @override
  String toString() => 'ListTrailsNotShared: $cause';
}

/// Everyone the trail or list [id] is shared with. Only its author sees all
/// of them. The changes throw when the server refuses them.
@riverpod
class Shares extends _$Shares {
  @override
  Future<List<ObjectShare>> build(ShareTarget target, String id) =>
      fetchShares(ref.watch(apiProvider), target, id);

  /// Lets [person] view the trail or list, and with a list also the user's
  /// [privateTrails] in it.
  Future<void> add(
    ActorSearchResult person, {
    List<String> privateTrails = const [],
  }) => _change((api) async {
    await createShare(api, target, id, actorIri: person.iri);
    state = AsyncData(await fetchShares(api, target, id));

    if (!person.isLocal || privateTrails.isEmpty) return;
    try {
      await grantMissingAccess(
        api,
        await findMissingAccess(
          api,
          readers: [(id: person.id, iri: person.iri, name: person.username)],
          trailIds: privateTrails,
        ),
      );
    } catch (e) {
      throw ListTrailsNotShared(e);
    } finally {
      for (final trailId in privateTrails) {
        ref.invalidate(trailProvider(trailId));
      }
    }
  });

  Future<void> setPermission(ObjectShare share, {required bool canEdit}) =>
      _change((api) async {
        await api.post(
          '${target.path}/${share.id}',
          data: {'permission': canEdit ? 'edit' : 'view'},
        );
        state = AsyncData([
          for (final other in state.value ?? const <ObjectShare>[])
            other.id == share.id
                ? share.withPermission(canEdit: canEdit)
                : other,
        ]);
      });

  Future<void> remove(ObjectShare share) => _change((api) async {
    await api.delete('${target.path}/${share.id}');
    state = AsyncData([
      for (final other in state.value ?? const <ObjectShare>[])
        if (other.id != share.id) other,
    ]);
  });

  /// Finishes [change] even if the screen closes meanwhile, then refreshes the
  /// page of the trail or list.
  Future<void> _change(Future<void> Function(Dio api) change) async {
    final link = ref.keepAlive();
    try {
      await change(ref.read(apiProvider));
    } finally {
      switch (target) {
        case ShareTarget.trail:
          ref.invalidate(trailProvider(id));
        case ShareTarget.list:
          ref.invalidate(listProvider(id));
      }
      link.close();
    }
  }
}
