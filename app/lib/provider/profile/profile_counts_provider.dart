import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/util/pb_filter.dart';

part 'profile_counts_provider.g.dart';

class ProfileCounts {
  final int trailCount;
  final int listCount;
  const ProfileCounts({required this.trailCount, required this.listCount});
}

/// The number of trails and lists of the actor [actorId].
///
/// This server stores only the trails and lists of a remote actor that someone
/// here has opened or received, so for a profile on another instance
/// [remoteHandle] is set and the profile routes ask that instance. They answer
/// from the search index, which stops counting at 1000; the records counted
/// for a local actor have no such limit.
@riverpod
Future<ProfileCounts> profileCounts(
  Ref ref,
  String actorId, {
  String? remoteHandle,
}) async {
  final api = ref.watch(apiProvider);
  if (remoteHandle != null) {
    const search = {
      'q': '',
      'options': {'hitsPerPage': 1, 'page': 1},
    };
    final results = await Future.wait([
      api.post('/profile/$remoteHandle/trails', data: search),
      api.post('/profile/$remoteHandle/lists', data: search),
    ]);
    int total(int i) => (results[i].data['totalHits'] as num?)?.toInt() ?? 0;
    return ProfileCounts(trailCount: total(0), listCount: total(1));
  }
  // `actorId` is a server-issued id rather than free text, so this is defence
  // in depth rather than a live hole — but the raw-interpolation pattern is
  // what spreads, and the next collection it lands on may not be as harmless.
  final author = escapePbFilterValue(actorId);
  final results = await Future.wait([
    api.get(
      '/trail',
      queryParameters: {'filter': "author='$author'", 'perPage': 1},
    ),
    api.get(
      '/list',
      queryParameters: {'filter': "author='$author'", 'perPage': 1},
    ),
  ]);
  final trailCount = (results[0].data['totalItems'] as num?)?.toInt() ?? 0;
  final listCount = (results[1].data['totalItems'] as num?)?.toInt() ?? 0;
  return ProfileCounts(trailCount: trailCount, listCount: listCount);
}
