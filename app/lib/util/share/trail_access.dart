import 'package:dio/dio.dart';
import 'package:wanderer/models/object_share.dart';
import 'package:wanderer/util/pb_filter.dart';

/// Someone who can open a list.
typedef ListReader = ({String id, String iri, String name});

/// A private trail that [reader] cannot see yet.
typedef MissingAccess = ({ListReader reader, String trailId});

/// Everyone the [target] with this [id] is shared with.
Future<List<ObjectShare>> fetchShares(
  Dio api,
  ShareTarget target,
  String id,
) async {
  final response = await api.get(
    target.path,
    queryParameters: {
      'filter': "${target.name}='${escapePbFilterValue(id)}'",
      'expand': 'actor',
      'sort': 'created',
      'perPage': -1,
    },
  );
  final List<dynamic> items = response.data['items'] ?? const [];
  return [for (final item in items) ObjectShare.fromJson(item)];
}

/// The people on this instance among [shares]. Private trails can't be shared
/// with anyone else.
List<ListReader> localReaders(Iterable<ObjectShare> shares) => [
  for (final share in shares)
    if (share.actor case final actor? when actor.isLocal)
      (id: actor.id, iri: actor.iri, name: actor.username),
];

/// Which of the user's private trails [trailIds] each of the [readers] cannot
/// see yet.
Future<List<MissingAccess>> findMissingAccess(
  Dio api, {
  required Iterable<ListReader> readers,
  required Iterable<String> trailIds,
}) async {
  if (trailIds.isEmpty) return const [];
  final missing = <MissingAccess>[];
  for (final reader in readers) {
    final response = await api.get(
      ShareTarget.trail.path,
      queryParameters: {
        'filter': "actor='${escapePbFilterValue(reader.id)}'",
        'perPage': -1,
      },
    );
    final List<dynamic> items = response.data['items'] ?? const [];
    final shared = {for (final item in items) item['trail']};
    missing.addAll([
      for (final trailId in trailIds)
        if (!shared.contains(trailId)) (reader: reader, trailId: trailId),
    ]);
  }
  return missing;
}

/// Lets the people in [missing] view the trails they are missing.
Future<void> grantMissingAccess(
  Dio api,
  Iterable<MissingAccess> missing,
) async {
  for (final entry in missing) {
    await createShare(
      api,
      ShareTarget.trail,
      entry.trailId,
      actorIri: entry.reader.iri,
    );
  }
}

/// Shares for viewing. The server wants the person's IRI, not their id.
Future<void> createShare(
  Dio api,
  ShareTarget target,
  String id, {
  required String actorIri,
}) => api.put(
  target.path,
  data: {'actor': actorIri, target.name: id, 'permission': 'view'},
);
