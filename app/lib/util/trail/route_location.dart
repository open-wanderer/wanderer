// The single sanctioned way to build a trail detail/map route path.
//
// `TrailEntity.toModel()` blanks a local-sentinel id: a not-yet-
// uploaded trail's `Trail.id` is `''`, so `'/trail/${trail.id}'` becomes
// `'/trail/'`. go_router 17.3.0's `canonicalUri` normalizes that to `'/trail'`
// -- a path with no GoRoute, which go_router renders as a no-route error page
// instead of the detail screen. Every push that interpolates a trail id must
// go through [trailDetailLocation] / [trailMapLocation] instead of building
// the path inline. A null return means "not addressable"; callers must
// disable the affordance rather than push it.

import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/trail_summary.dart';

/// The `/trail/...` route location for [trail], or null when [trail] cannot
/// be addressed at all.
///
/// An unsynced trail (per [isUnsyncedState]) is addressed by its
/// [TrailSummary.localId] via `/trail/local/<localId>`; null when
/// [TrailSummary.localId] is null or empty. A synced trail is addressed by
/// its [TrailSummary.id] via `/trail/<id>`; null when [TrailSummary.id] is
/// empty.
///
/// [remoteHandle] is the author's handle when [trail] was listed by another
/// instance, see [recordLocation].
String? trailDetailLocation(TrailSummary trail, {String? remoteHandle}) {
  if (isUnsyncedState(trail.syncState)) {
    final localId = trail.localId;
    if (localId == null || localId.isEmpty) return null;
    return '/trail/local/$localId';
  }
  if (trail.id.isEmpty) return null;
  return recordLocation('/trail', trail.id, remoteHandle: remoteHandle);
}

/// The `/trail/.../map` route location for [trail], or null under the same
/// conditions as [trailDetailLocation].
String? trailMapLocation(TrailSummary trail) {
  final base = trailDetailLocation(trail);
  if (base == null) return null;
  return '$base/map';
}

/// The route location of the record [id] below [base], `/trail` or `/list`.
///
/// Records that another instance listed carry that instance's ids. The server
/// finds them only together with the author's handle, so [remoteHandle] must
/// be set for them; the route then looks up the id of the copy stored here.
String recordLocation(String base, String id, {String? remoteHandle}) {
  if (remoteHandle == null) return '$base/$id';
  return Uri(
    path: '$base/$id',
    queryParameters: {'handle': remoteHandle},
  ).toString();
}

/// [handle] when it names an account on another instance than [serverUrl],
/// otherwise null: `@alice` and `@alice@<this server>` are local.
String? remoteHandleOf(String handle, String? serverUrl) {
  final at = handle.lastIndexOf('@');
  if (at <= 0 || at == handle.length - 1) return null;
  final domain = handle.substring(at + 1).toLowerCase();
  final server = Uri.tryParse(serverUrl ?? '');
  if (server != null && (domain == server.host || domain == server.authority)) {
    return null;
  }
  return handle;
}
