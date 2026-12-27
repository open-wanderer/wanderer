import 'package:flutter/foundation.dart';
import 'package:maplibre/maplibre.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/store/current_account.dart';
import 'package:wanderer/util/geo/polyline.dart';

part 'trail_polyline_provider.g.dart';

/// The encoded route line stored with the signed-in account's library copy of
/// [trailId], or null when there is none.
///
/// Trail rows are shared by every account on the device, so the account filter
/// is what keeps another account's private line off the map. Any failure reads
/// as "nothing stored": `objectBoxProvider` throws in a container that does not
/// override it, and a store fault must not break the map.
@riverpod
String? storedTrailPolyline(Ref ref, String trailId) {
  try {
    final store = ref.read(objectBoxProvider);
    final accountId = currentAccountId(store);
    if (accountId == null) return null;

    final query = store
        .box<TrailEntity>()
        .query(
          TrailEntity_.id.equals(trailId) &
              TrailEntity_.savedByUserIds.containsElement(accountId),
        )
        .build();
    final entity = query.findFirst();
    query.close();
    return entity?.polyline;
  } catch (e) {
    debugPrint('trail_polyline_provider: stored line of "$trailId" failed: $e');
    return null;
  }
}

/// The route line of [trailId], or null when there is none to draw.
///
/// The stored copy of a library trail comes first, online and offline, without
/// a request. Without a usable stored line the server is asked, but only while
/// online: offline the answer is simply null. A line that does not decode
/// counts as none.
@riverpod
Future<List<Geographic>?> trailPolyline(Ref ref, String trailId) async {
  final stored = _decode(ref.read(storedTrailPolylineProvider(trailId)));
  if (stored != null) return stored;

  if (!ref.read(onlineStatusProvider)) return null;

  final api = ref.read(apiProvider);

  final response = await api.get('/trail/$trailId');
  if (response.data == null) return null;

  final trail = Trail.fromJson(response.data);
  return _decode(trail.polyline);
}

List<Geographic>? _decode(String? encoded) {
  if (encoded == null || encoded.isEmpty) return null;
  try {
    final points = PolylineUtil.decode(encoded);
    return points.isEmpty ? null : points;
  } catch (e) {
    debugPrint('trail_polyline_provider: a route line did not decode: $e');
    return null;
  }
}
