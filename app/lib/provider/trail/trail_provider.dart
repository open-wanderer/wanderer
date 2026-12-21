import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_like.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/store/current_account.dart';
import 'package:wanderer/store/local_trail_store.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/gpx/track_file.dart';

part 'trail_provider.g.dart';

/// The trail record for [id] with the relations the detail screen shows, and
/// no line: neither the GPX nor the track is fetched here. [showBlocked] is
/// the actor id of a blocked author whose content the viewer chose to see.
Future<Trail> _fetchTrailRecord(
  Dio api,
  String id, {
  String? showBlocked,
}) async {
  final response = await api.get(
    "/trail/$id",
    queryParameters: {
      "expand": "category,waypoints_via_trail,trail_share_via_trail.actor,trail_like_via_trail,tags,author",
      "show_blocked": ?showBlocked,
    },
  );

  if (response.data == null) {
    throw Exception("No trail data received from server");
  }

  return Trail.fromJson(response.data);
}

/// Fetches trail [id] from the server, network-only.
///
/// Extracted out of `TrailNotifier.build` so the edit flow has a seam that
/// CANNOT serve a cached model: this function never reads
/// ObjectBox and never falls back to the stored copy, unlike `build`, which
/// wraps this call in its own `try`/`catch` and falls back to the offline
/// cache on failure. Throws on any failure -- the caller decides what
/// "no server trail" means for its own flow.
Future<Trail> fetchServerTrail(Dio api, String id) async {
  return _withServerGpx(api, await _fetchTrailRecord(api, id));
}

/// Asks the server whether the viewer may see trail [id] while looking at the
/// content of the blocked user [showBlocked]. Throws when the request fails;
/// a 403 or 404 means the trail is no longer available to the viewer.
Future<void> checkTrailAccess(
  Dio api,
  String id, {
  required String showBlocked,
}) async {
  await _fetchTrailRecord(api, id, showBlocked: showBlocked);
}

/// [trail] with the Gpx parsed from its GPX file on the server, as
/// `expand.gpx`, and the GPX text as `expand.gpxData`. A trail without a GPX
/// file is returned as it is. Throws when the request or the parse fails.
Future<Trail> _withServerGpx(Dio api, Trail trail) async {
  if (trail.gpx != null && trail.gpx!.isNotEmpty) {
    final gpxResponse = await api.get("/files/trails/${trail.id}/${trail.gpx}");

    if (gpxResponse.data == null) {
      throw Exception("No gpx data received from server");
    }

    // parseGpxSafely, not a bare GpxReader: this GPX came off the server
    // and was authored by any user on the instance (or federated in), so
    // it needs the full sanitize chain. Parsing it directly used to throw
    // FormatException on tags package:gpx parses with the throwing
    // double.parse/int.parse (<hdop></hdop>, <sat></sat>, <pdop>N/A</pdop>
    // and friends) — and a broad `catch` around this call would swallow it
    // and silently degrade to the offline cache, showing a stale trail with
    // no indication why.
    //
    // compute(): a long trail's XML parse is tens of milliseconds of
    // synchronous CPU, and this runs on every trail-detail open — off the
    // UI thread it stops eating the open animation's frames. compute (not a
    // raw Isolate.run closure): a closure captures its enclosing scope
    // frame, which here can drag non-sendable objects into the isolate
    // message; compute sends exactly the string. Throws propagate across
    // the isolate boundary unchanged, so the error semantics above are
    // preserved.
    final parsedGpx = await compute(parseGpxSafely, gpxResponse.data as String);

    trail = trail.copyWith(
      expand: (trail.expand ?? const TrailExpand()).copyWith(
        gpx: parsedGpx,
        gpxData: gpxResponse.data,
      ),
    );
  }

  return trail;
}

/// Fetches trail [id] with its line from the server's compressed track
/// (`GET /trail/{id}/track`) instead of the GPX file.
///
/// The decoded track becomes `expand.gpx`, the Gpx the map, the chart and
/// navigation already consume, and `expand.elevationSource` carries the
/// server's elevation marker. `expand.gpxData` stays null: no GPX text was
/// fetched (a download fetches it on its own, see [trailWithGpxForDownload]).
///
/// The track is the fast path. A missing track (404, silent) or any other
/// track failure (network, too large, malformed; logged) falls back to the
/// trail's GPX file, loaded the way [fetchServerTrail] does. Map, chart and
/// navigation then get `expand.gpx` (and `expand.gpxData`) from servers without
/// the track route and for records whose track is not written yet. When the GPX
/// fails too, that is logged and the record is returned without a line. A
/// failure of the record request and a cancelled request throw.
Future<Trail> fetchServerTrailWithTrack(Dio api, String id) async {
  final trail = await _fetchTrailRecord(api, id);

  if (trail.gpx == null || trail.gpx!.isEmpty) return trail;

  try {
    final response = await api.get(
      "/trail/$id/track",
      options: Options(responseType: ResponseType.bytes),
    );
    final data = response.data;
    if (data is! List<int>) {
      throw const TrackFormatException('The track response has no body');
    }
    final decoded = await compute(decodeTrack, Uint8List.fromList(data));

    return trail.copyWith(
      expand: (trail.expand ?? const TrailExpand()).copyWith(
        gpx: decoded.gpx,
        elevationSource: decoded.elevation,
      ),
    );
  } on DioException catch (e) {
    // Signing out cancels the session's requests; a fallback would go out
    // under the next session.
    if (e.type == DioExceptionType.cancel) rethrow;
    if (e.response?.statusCode != 404) {
      debugPrint('fetchServerTrailWithTrack: track of "$id" failed: $e');
    }
  } catch (e) {
    debugPrint('fetchServerTrailWithTrack: track of "$id" failed: $e');
  }

  try {
    return await _withServerGpx(api, trail);
  } on DioException catch (e) {
    if (e.type == DioExceptionType.cancel) rethrow;
    debugPrint('fetchServerTrailWithTrack: GPX of "$id" failed: $e');
    return trail;
  } catch (e) {
    debugPrint('fetchServerTrailWithTrack: GPX of "$id" failed: $e');
    return trail;
  }
}

/// Fetches trail [id] for display: the GPX path for a trail in this device's
/// library ([onDevice], which also refreshes the downloaded row), the server
/// track for any other trail, or its GPX when the track can't be read.
Future<Trail> fetchDisplayTrail(Dio api, String id, {required bool onDevice}) {
  return onDevice
      ? fetchServerTrail(api, id)
      : fetchServerTrailWithTrack(api, id);
}

/// [trail] with the GPX text a download stores.
///
/// A trail opened from its server track carries no GPX text, and the download
/// stores `expand.gpxData` (`TrailEntity.fromModel`), so without it the
/// downloaded trail would have no route offline. This fetches the GPX through
/// [fetchServerTrail] only when it is missing: a trail that already carries
/// its GPX text, or has no GPX file at all, is returned as it is with no
/// request. Throws when a request fails, for the download's own error
/// handling to report.
Future<Trail> trailWithGpxForDownload(Dio api, Trail trail) async {
  final hasGpxText = trail.expand?.gpxData?.isNotEmpty ?? false;
  if (hasGpxText || trail.gpx == null || trail.gpx!.isEmpty) return trail;

  return fetchServerTrail(api, trail.id);
}

@riverpod
class TrailNotifier extends _$TrailNotifier {
  /// Online always fetches; the ObjectBox row is the offline fallback
  /// only (see the `catch` block below). Do not reintroduce a family-key flag
  /// for display source; that broke every consumer.
  @override
  FutureOr<Trail> build(String id) async {
    final api = ref.watch(apiProvider);

    try {
      // A trail in this account's library keeps the GPX path, which also
      // refreshes its row; any other trail draws from the server's track.
      final onDevice = _isOnDevice(id);
      final trail = await fetchDisplayTrail(api, id, onDevice: onDevice);

      // The record and the GPX are both already in hand at this
      // point, so writing them into a downloaded row costs zero additional
      // network traffic. Photos are deliberately not refreshed here --
      // that stays the explicit *Update* action's job. Only for a trail
      // fetched with its GPX: a track-drawn trail has no GPX text to store.
      if (onDevice) _refreshLibraryRow(trail);

      return trail;
    } catch (_) {
      final cached = _readCached(id);
      if (cached != null) return cached;
      rethrow;
    }
  }

  /// The trigger: opportunistically refreshes [trail]'s downloaded
  /// library row, if this account has one.
  ///
  /// Its own `try`/`catch` is not optional defensiveness -- this call sits
  /// INSIDE `build`'s `try`, so an escaping exception would be caught by the
  /// `catch (_)` above and silently downgrade a perfectly good server
  /// response to the stale cached copy, the exact inversion this phase
  /// exists to eliminate.
  void _refreshLibraryRow(Trail trail) {
    try {
      final store = ref.read(objectBoxProvider);
      final accountId = currentAccountId(store);
      if (accountId == null) return;
      applyServerTrailToLibraryRow(store, accountId: accountId, trail: trail);
    } catch (e) {
      debugPrint(
        'TrailNotifier: _refreshLibraryRow failed for "${trail.id}": $e',
      );
    }
  }

  /// Whether this account's device library holds [id]: the same
  /// account-scoped query as [_readCached]. False without a signed-in account
  /// or when the store cannot be read.
  bool _isOnDevice(String id) {
    try {
      final store = ref.read(objectBoxProvider);
      final userId = currentAccountId(store);
      if (userId == null) return false;

      final query = store
          .box<TrailEntity>()
          .query(
            TrailEntity_.id.equals(id) &
                TrailEntity_.savedByUserIds.containsElement(userId),
          )
          .build();
      final count = query.count();
      query.close();
      return count > 0;
    } catch (e) {
      debugPrint('TrailNotifier: library lookup for "$id" failed: $e');
      return false;
    }
  }

  /// The downloaded copy of [id], or null when there is no usable one.
  ///
  /// Scoped to the signed-in account: trail rows are shared and survive a
  /// logout (see `TrailEntity.savedByUserIds`), so an unfiltered read here
  /// would serve one account the cached copy of a private trail only another
  /// account had downloaded.
  Trail? _readCached(String id) {
    final store = ref.read(objectBoxProvider);
    final userId = currentAccountId(store);
    if (userId == null) return null;

    final box = store.box<TrailEntity>();
    final query = box
        .query(
          TrailEntity_.id.equals(id) &
              TrailEntity_.savedByUserIds.containsElement(userId),
        )
        .build();
    final entity = query.findFirst();
    query.close();
    if (entity == null) return null;

    // Guarded for the same reason as TrailLibraryNotifier.build(): toModel()
    // parses the cached GPX and can throw. Letting it escape when this is
    // called from the fetch failure's catch block would replace the ORIGINAL
    // failure (why we fell back to the cache at all) with an unrelated parse
    // error. A corrupt cache entry means "no usable cache", so report none and
    // let the caller surface the real cause.
    try {
      return entity.toModel();
    } catch (e, st) {
      debugPrint('TrailNotifier: cached trail "$id" failed to parse: $e\n$st');
      return null;
    }
  }

  Future<void> like(String actorId) async {
    final trail = state.value;
    if (trail == null) return;

    final api = ref.read(apiProvider);

    try {
      await api.put("/trail-like", data: {"actor": actorId, "trail": trail.id});

      final newLike = TrailLike(actor: actorId, trail: trail.id);

      state = AsyncData(
        trail.copyWith(
          likeCount: trail.likeCount + 1,
          expand: (trail.expand ?? const TrailExpand()).copyWith(
            trailLikeViaTrail: [
              ...(trail.expand?.trailLikeViaTrail ?? []),
              newLike,
            ],
          ),
        ),
      );
    } catch (_) {
      // Leave state unchanged on failure (graceful degradation).
    }
  }

  Future<void> unlike(String actorId) async {
    final trail = state.value;
    if (trail == null) return;

    final api = ref.read(apiProvider);

    try {
      await api.post(
        "/trail-like/delete",
        data: {"actor": actorId, "trail": trail.id},
      );

      final remaining = (trail.expand?.trailLikeViaTrail ?? [])
          .where((l) => l.actor != actorId)
          .toList();

      state = AsyncData(
        trail.copyWith(
          likeCount: trail.likeCount > 0 ? trail.likeCount - 1 : 0,
          expand: (trail.expand ?? const TrailExpand()).copyWith(
            trailLikeViaTrail: remaining,
          ),
        ),
      );
    } catch (_) {
      // Leave state unchanged on failure (graceful degradation).
    }
  }
}
