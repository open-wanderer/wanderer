import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart'
    show compute, debugPrint, listEquals, setEquals;
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wanderer/entities/category_entity.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/models/record.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/services/trail_fetch.dart';
import 'package:wanderer/store/app_photo_paths.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/gpx/gpx.dart';
import 'package:wanderer/util/image_cache.dart';
import 'package:wanderer/util/local/id.dart';
import 'package:wanderer/util/local/library_membership.dart';
import 'package:wanderer/util/route/valhalla.dart';
import 'package:wanderer/util/server_url.dart';

part 'trail_download_media.dart';

enum TrailDownloadFailure implements Exception {
  needsServerTrail,
  inventoryUnavailable,
  photoCopiesUncertain,
  firstClaimPhotosUnavailable,
  routeUnavailable,
  pendingChanges,
  changed,
  storage,
}

enum OfflineNavigationWarning { kept, unavailable }

class TrailDownloadResult {
  const TrailDownloadResult({
    required this.photosKept,
    required this.photosUnavailable,
    this.photosDeferred = 0,
    this.hasQueuedPicks = false,
    this.navigation,
  });

  final int photosKept;
  final int photosUnavailable;
  final int photosDeferred;

  /// Queued capture picks are not part of the separately downloaded cache.
  final bool hasQueuedPicks;
  final OfflineNavigationWarning? navigation;

  bool get isPartial =>
      photosKept != 0 ||
      photosUnavailable != 0 ||
      photosDeferred != 0 ||
      hasQueuedPicks ||
      navigation != null;
}

class TrailDownloadService {
  TrailDownloadService(this._store, Dio api, {Dio? photoApi})
    : _api = api,
      _photoApi =
          photoApi ??
          Dio(BaseOptions(connectTimeout: api.options.connectTimeout));

  final Store _store;
  final Dio _api;
  final Dio _photoApi;

  /// A first download can continue to use the online display model. If a row
  /// already exists (even for another account), a model is never enough to
  /// replace its snapshot. Go through the same fresh inventory check as Update.
  Future<TrailDownloadResult> downloadTrail(
    Trail trail, {
    CancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
    List<Subcategory> subcategories = const [],
    String? savedByUserId,
    bool Function()? isSessionCurrent,
  }) async {
    if (trail.isLocal || isUnsyncedState(trail.syncState)) {
      throw TrailDownloadFailure.needsServerTrail;
    }
    _checkServerId(trail.id);
    final previous = _snapshot(trail.id);
    final scope = _scope(cancelToken, savedByUserId, isSessionCurrent);
    if (previous != null || _hasWaypointCollision(trail)) {
      // An old orphan can outlive an otherwise removed download. Adopting
      // an existing row is not a first write based on a display model.
      return _refresh(trail.id, previous, scope, subcategories, onProgress);
    }
    return _save(trail, null, scope, subcategories, onProgress);
  }

  /// Explicit Update takes only the id from the UI. A cached/display model
  /// (including its default empty lists) cannot be passed as inventory proof.
  Future<TrailDownloadResult> refreshTrail(
    String trailId, {
    required String? savedByUserId,
    CancelToken? cancelToken,
    void Function(int done, int total)? onProgress,
    List<Subcategory> subcategories = const [],
    bool Function()? isSessionCurrent,
  }) async {
    _checkServerId(trailId);
    final scope = _scope(cancelToken, savedByUserId, isSessionCurrent);
    final previous = _snapshot(trailId);
    if (savedByUserId == null ||
        previous == null ||
        !previous.trail.savedByUserIds.contains(savedByUserId)) {
      throw TrailDownloadFailure.changed;
    }
    return _refresh(
      trailId,
      previous,
      scope,
      subcategories,
      onProgress,
      requireMembership: true,
    );
  }

  void _checkServerId(String id) {
    if (isLocalId(id)) throw TrailDownloadFailure.needsServerTrail;
    try {
      recordIdDirSegment(id);
    } on ArgumentError {
      throw TrailDownloadFailure.needsServerTrail;
    }
  }

  _DownloadScope _scope(
    CancelToken? token,
    String? account,
    bool Function()? isSessionCurrent,
  ) => _DownloadScope(
    _store,
    _api,
    token ?? CancelToken(),
    account,
    isSessionCurrent,
  );

  Future<TrailDownloadResult> _refresh(
    String trailId,
    _OfflineSnapshot? previous,
    _DownloadScope scope,
    List<Subcategory> subcategories,
    void Function(int, int)? onProgress, {
    bool requireMembership = false,
  }) async {
    scope.check(requireAccount: true);
    final old = previous?.trail;
    final pendingCapture =
        old != null && old.localId != null && isUnsyncedState(old.syncState);
    if (pendingCapture &&
        (requireMembership || !_canDownloadPendingCapture(old, scope))) {
      throw TrailDownloadFailure.pendingChanges;
    }
    final ({Trail trail, bool complete}) inventory;
    try {
      inventory = await fetchTrailWithPhotoInventory(
        _api,
        scope.base,
        trailId,
        cancelToken: scope.token,
      );
    } catch (_) {
      scope.check(requireAccount: true);
      throw TrailDownloadFailure.inventoryUnavailable;
    }
    scope.check(requireAccount: true);
    final listed = inventory.trail;
    if (!inventory.complete &&
        (pendingCapture || _hasWaypointCollision(listed, previous: previous))) {
      throw TrailDownloadFailure.inventoryUnavailable;
    }
    if (pendingCapture) {
      return _savePendingCapture(listed, previous!, scope, onProgress);
    }
    if (!inventory.complete && previous != null) {
      final ids = listed.expand!.waypointsViaTrail!
          .map((item) => item.id)
          .toSet();
      // An old PocketBase expand can be truncated before access filtering.
      // Its inline photo fields are usable, but an omitted cached waypoint
      // cannot be assumed deleted just because the returned expand is short.
      if (previous.waypoints.keys.any(
        (id) => !isLocalId(id) && !ids.contains(id),
      )) {
        throw TrailDownloadFailure.inventoryUnavailable;
      }
    }
    final Trail trail;
    try {
      trail = await fetchTrailGpx(
        _api,
        listed,
        base: scope.base,
        cancelToken: scope.token,
      );
    } catch (_) {
      scope.check(requireAccount: true);
      throw TrailDownloadFailure.routeUnavailable;
    }
    scope.check(requireAccount: true);
    final gpx = trail.expand?.gpx;
    final points = gpx?.allPoints;
    final workingNav = _workingNavigation(old?.navCacheJson) != null;
    final oldHasGpx = old?.gpxData?.isNotEmpty ?? false;
    // Pre-track-normalization downloads can have valid rtepts but no
    // trkpts. Allow a freshly parsed identical route-only file (or a new
    // one with no old route to protect), without manufacturing directions.
    final validRouteOnly =
        !workingNav &&
        (!oldHasGpx || old!.gpxData == trail.expand?.gpxData) &&
        (gpx?.rtes.any(
              (route) =>
                  route.rtepts.where(hasUsablePosition).take(2).length == 2,
            ) ??
            false);
    if ((points == null || points.length < 2) &&
        !validRouteOnly &&
        (oldHasGpx || workingNav || (trail.gpx?.isNotEmpty ?? false))) {
      throw TrailDownloadFailure.routeUnavailable;
    }
    return _save(
      trail,
      previous,
      scope,
      subcategories,
      onProgress,
      requireMembership: requireMembership,
      verifiedInventory: inventory.complete,
    );
  }

  // Do not claim shared or mixed cache/capture rows through this path:
  // an account must not inherit stale downloaded files from a prior holder.
  bool _canDownloadPendingCapture(TrailEntity row, _DownloadScope scope) =>
      row.localId != null &&
      row.owner != null &&
      row.owner == scope.account &&
      row.savedByUserIds.isEmpty &&
      (row.syncState == TrailSyncState.pending ||
          row.syncState == TrailSyncState.failed) &&
      row.photos.every(isServerPhotoReference) &&
      row.waypoints.every(
        (point) =>
            point.downloadedPhotos.isEmpty &&
            point.photos.every(isServerPhotoReference),
      );

  Future<TrailDownloadResult> _savePendingCapture(
    Trail trail,
    _OfflineSnapshot previous,
    _DownloadScope scope,
    void Function(int, int)? onProgress,
  ) async {
    void check() => scope.check(requireAccount: true);
    final points = trail.expand!.waypointsViaTrail!;
    void checkInventory(_OfflineSnapshot snapshot) {
      final actor = _store.box<UserEntity>().getAll().firstOrNull?.actorId;
      // No new, deleted or ambiguous server waypoint can change the drain's
      // list of work. Local-only waypoints are outside the server inventory.
      if (actor == null ||
          actor.isEmpty ||
          actor == '000000000000000' ||
          actor != trail.author ||
          !setEquals(
            snapshot.waypoints.keys.where((id) => !isLocalId(id)).toSet(),
            points.map((point) => point.id).toSet(),
          )) {
        throw TrailDownloadFailure.changed;
      }
    }

    checkInventory(previous);
    final newFiles = <String>{};
    var committed = false;
    try {
      final documents = (await getApplicationDocumentsDirectory()).path;
      check();
      configurePhotoDocumentsDirectory(documents);
      final media = _OfflineMedia(documents, scope, _photoApi, check, newFiles);
      final locations = [
        for (final point in points)
          _PhotoLocation(
            point,
            point.photos,
            p.join(
              documents,
              'library',
              recordIdDirSegment(trail.id),
              'waypoints',
              recordIdDirSegment(point.id),
              'photos',
            ),
            const [],
          ),
      ];
      await media.download(locations, onProgress, allowCachedCopies: false);
      check();
      if (media.unavailable != 0) {
        throw TrailDownloadFailure.firstClaimPhotosUnavailable;
      }
      final hasQueuedPicks = _store.runInTransaction(TxMode.write, () {
        check();
        final current = _snapshot(trail.id);
        if (current == null ||
            !_canDownloadPendingCapture(current.trail, scope) ||
            !_sameSnapshot(previous, current) ||
            current.trail.syncAttempts != previous.trail.syncAttempts ||
            current.trail.syncNextAttemptAt !=
                previous.trail.syncNextAttemptAt) {
          throw TrailDownloadFailure.changed;
        }
        checkInventory(current);
        final waypointBox = _store.box<WaypointEntity>();
        for (final loc in locations) {
          final saved = loc.saved;
          if (saved.isEmpty) continue;
          final waypoint = current.waypoints[loc.record.id]!;
          waypoint.downloadedPhotos = saved.map(media.storedPath).toList();
          waypointBox.put(waypoint);
        }
        final row = current.trail;
        row.savedByUserIds = libraryMembersAfterSave(
          row.savedByUserIds,
          scope.account,
        );
        _store.box<TrailEntity>().put(row);
        return current.hasQueuedPicks;
      });
      committed = true;
      // The drain replaces TrailEntity.photos with upload receipts. Unlike
      // waypoint downloads, a route photo has no separate durable slot.
      return TrailDownloadResult(
        photosKept: 0,
        photosUnavailable: 0,
        photosDeferred: trail.photos.length,
        hasQueuedPicks: hasQueuedPicks,
      );
    } on FileSystemException catch (_) {
      throw TrailDownloadFailure.storage;
    } finally {
      if (!committed) {
        for (final path in newFiles) {
          _deleteFileBestEffort(path);
        }
      }
    }
  }

  Future<TrailDownloadResult> _save(
    Trail trail,
    _OfflineSnapshot? previous,
    _DownloadScope scope,
    List<Subcategory> subcategories,
    void Function(int, int)? onProgress, {
    bool requireMembership = false,
    bool verifiedInventory = false,
  }) async {
    void check() =>
        scope.check(requireAccount: previous != null || verifiedInventory);
    check();
    final wasMember =
        previous?.trail.savedByUserIds.contains(scope.account) ?? false;
    final firstClaim = previous != null && !wasMember;
    // Resolve the route and navigation together before producing any new
    // files. Without valid new navigation, changed route inputs must not
    // replace the offline snapshot that still has working directions.
    final nav = await _navigation(trail, previous, scope, subcategories, check);
    check();
    final newFiles = <String>{};
    var committed = false;
    try {
      final documents = (await getApplicationDocumentsDirectory()).path;
      check();
      configurePhotoDocumentsDirectory(documents);
      final trailDir = p.join(
        documents,
        'library',
        recordIdDirSegment(trail.id),
      );
      final photosDir = p.join(trailDir, 'photos');
      String waypointDir(String id) =>
          p.join(trailDir, 'waypoints', recordIdDirSegment(id), 'photos');
      final oldWaypoints =
          previous?.waypoints ?? const <String, WaypointEntity>{};
      final orderedPhotos = trail.photos.toList();
      if (trail.thumbnail > 0 && trail.thumbnail < orderedPhotos.length) {
        orderedPhotos.insert(0, orderedPhotos.removeAt(trail.thumbnail));
      }
      final waypoints = trail.expand?.waypointsViaTrail ?? const [];
      final waypointIds = waypoints.map((item) => item.id).toSet();
      final media = _OfflineMedia(documents, scope, _photoApi, check, newFiles);
      final locations = [
        _PhotoLocation(
          trail,
          orderedPhotos,
          photosDir,
          previous?.trail.photos ?? const [],
        ),
        for (final waypoint in waypoints)
          _PhotoLocation(
            waypoint,
            waypoint.photos,
            waypointDir(waypoint.id),
            _waypointCachePaths(
              media,
              waypointDir(waypoint.id),
              oldWaypoints[waypoint.id],
            ),
            previousUrls: oldWaypoints[waypoint.id]?.photos ?? const [],
            legacyNames: _OfflineMedia.waypointLegacyNames(
              oldWaypoints[waypoint.id],
            ),
          ),
      ];
      await media.download(
        locations,
        onProgress,
        allowCachedCopies: !firstClaim,
      );
      check();
      // A verified listing authorizes the relationship, not its file body.
      // The file endpoint can deliberately hide access denial as 404.
      if (firstClaim && media.unavailable > 0) {
        throw TrailDownloadFailure.firstClaimPhotosUnavailable;
      }

      final removed = <String>{
        for (final loc in locations) ...media.retiredPaths(loc),
        for (final waypoint in oldWaypoints.values)
          if (!waypointIds.contains(waypoint.id))
            ...media.retiredPaths(
              _PhotoLocation(
                waypoint.toModel(),
                const [],
                waypointDir(waypoint.id),
                _waypointCachePaths(media, waypointDir(waypoint.id), waypoint),
                legacyNames: _OfflineMedia.waypointLegacyNames(waypoint),
              ),
            ),
      };
      final box = _store.box<TrailEntity>();
      _store.runInTransaction(TxMode.write, () {
        check();
        final current = _snapshot(trail.id);
        final existing = current?.trail;
        final isMember =
            existing?.savedByUserIds.contains(scope.account) ?? false;
        if (!_sameSnapshot(previous, current) ||
            wasMember != isMember ||
            (requireMembership && !isMember)) {
          throw TrailDownloadFailure.changed;
        }

        final entity = TrailEntity.fromModel(trail, store: _store);
        entity.obxId = existing?.obxId ?? 0;
        entity.savedByUserIds = libraryMembersAfterSave(
          existing?.savedByUserIds ?? const [],
          scope.account,
        );
        entity.owner = existing?.owner;
        entity.localId = existing?.localId;
        entity.syncState = existing?.syncState ?? entity.syncState;
        entity.syncAttempts = existing?.syncAttempts ?? 0;
        entity.syncNextAttemptAt = existing?.syncNextAttemptAt;
        entity.localPhotos = existing?.localPhotos ?? const [];
        entity.navCacheJson = nav.json;
        entity.photos = locations.first.saved.map(media.storedPath).toList();
        if (existing != null) {
          if (trail.expand?.author == null)
            entity.author.targetId = existing.author.targetId;
          if (trail.expand?.category == null)
            entity.category.targetId = existing.category.targetId;
          entity.authorRecordId ??= existing.authorRecordId;
          entity.categoryRecordId ??= existing.categoryRecordId;
        }

        final waypointBox = _store.box<WaypointEntity>();
        final nextWaypoints = {
          for (final loc in locations.skip(1)) loc.record.id: loc,
        };
        for (final waypoint in entity.waypoints) {
          final old = oldWaypoints[waypoint.id];
          final location = nextWaypoints[waypoint.id]!;
          var local = _localWaypointPhotos(media, location.dir, old);
          if (old == null) {
            final orphan = _find(
              waypointBox,
              WaypointEntity_.id.equals(waypoint.id),
            );
            if (orphan != null) {
              if (!verifiedInventory) {
                throw TrailDownloadFailure.inventoryUnavailable;
              }
              local = _adoptOrphan(
                box,
                media,
                location,
                orphan,
                waypoint,
                wasMember,
              );
            }
          } else {
            waypoint.obxId = old.obxId;
            waypoint.localKey = old.localKey;
          }
          waypoint.localPhotos = local;
          waypoint.downloadedPhotos = location.saved
              .map(media.storedPath)
              .toList();
        }
        for (final old in oldWaypoints.values) {
          if (nextWaypoints.containsKey(old.id)) continue;
          final local = _localWaypointPhotos(media, waypointDir(old.id), old);
          if (local.isNotEmpty || isLocalId(old.id)) {
            // An authoritative server list says nothing about local picks.
            old.localPhotos = local;
            old.downloadedPhotos = [];
            entity.waypoints.add(old);
          } else {
            waypointBox.remove(old.obxId);
          }
        }
        box.put(entity);
      });
      committed = true;
      // This is best-effort and strictly post-commit; no directory sweep.
      // In particular, an aborted refresh only removes its own new files.
      _pruneUnreferenced(media, removed);
      return TrailDownloadResult(
        photosKept: media.kept,
        photosUnavailable: media.unavailable,
        navigation: nav.warning,
      );
    } on FileSystemException catch (_) {
      throw TrailDownloadFailure.storage;
    } finally {
      if (!committed) {
        for (final path in newFiles) {
          _deleteFileBestEffort(path);
        }
      }
    }
  }

  bool _hasWaypointCollision(Trail trail, {_OfflineSnapshot? previous}) {
    final ids = trail.expand?.waypointsViaTrail
        ?.where((item) => previous?.waypoints.containsKey(item.id) != true)
        .map((point) => point.id)
        .toList();
    return ids != null &&
        ids.isNotEmpty &&
        _find(_store.box<WaypointEntity>(), WaypointEntity_.id.oneOf(ids)) !=
            null;
  }

  List<String> _adoptOrphan(
    Box<TrailEntity> box,
    _OfflineMedia media,
    _PhotoLocation location,
    WaypointEntity old,
    WaypointEntity incoming,
    bool wasMember,
  ) {
    final parent = old.trail.targetId;
    if (old.id != incoming.id || (parent != 0 && box.get(parent) != null)) {
      throw TrailDownloadFailure.changed;
    }
    // The marked list proves which row can be reused, not where the old
    // refs came from. A stamped former local waypoint may have no author.
    incoming.obxId = old.obxId;
    if (old.author.isEmpty ||
        old.author == '000000000000000' ||
        old.author != incoming.author) {
      return [];
    }
    final picks = [
      for (final stored in old.localPhotos)
        if (_isDetachedOwnPick(box, media, old, stored)) stored,
    ];
    if (picks.isNotEmpty) incoming.localKey = old.localKey;
    if (wasMember) {
      media.keepDetachedCopies(
        location,
        [...old.downloadedPhotos, ...old.localPhotos],
        old.photos,
        _OfflineMedia.waypointLegacyNames(old),
      );
    }
    return picks;
  }

  bool _isDetachedOwnPick(
    Box<TrailEntity> box,
    _OfflineMedia media,
    WaypointEntity point,
    String stored,
  ) {
    final path = media.exactStoredPath(stored);
    if (path == null || !p.isWithin(media.documents, path)) return false;
    final parts = p.split(p.relative(path, from: media.documents));
    if (parts.length != 6 ||
        parts[0] != 'unsynced' ||
        parts[1] != media.scope.account ||
        !RegExp(r'^local-\d+-\d+$').hasMatch(parts[2]) ||
        parts[3] != 'waypoints' ||
        parts[4] != (point.localKey ?? point.id)) {
      return false;
    }
    final user = _store.box<UserEntity>().getAll().firstOrNull;
    return user?.id == media.scope.account &&
        user?.actorId == point.author &&
        _find(box, TrailEntity_.localId.equals(parts[2])) == null &&
        media.isFileInOwnedDirectory(path);
  }

  List<String> _waypointCachePaths(
    _OfflineMedia media,
    String dir,
    WaypointEntity? waypoint,
  ) {
    final names = _OfflineMedia.waypointLegacyNames(waypoint);
    return [
      ...?waypoint?.downloadedPhotos,
      for (final path in waypoint?.localPhotos ?? const <String>[])
        if (media.knownCachePath(dir, path, names) != null) path,
    ];
  }

  List<String> _localWaypointPhotos(
    _OfflineMedia media,
    String dir,
    WaypointEntity? waypoint,
  ) => [
    for (final path in waypoint?.localPhotos ?? const <String>[])
      if (media.knownCachePath(
            dir,
            path,
            _OfflineMedia.waypointLegacyNames(waypoint),
          ) ==
          null)
        path,
  ];

  void _pruneUnreferenced(_OfflineMedia media, Set<String> paths) {
    for (final path in paths) {
      try {
        bool isReferenced(String value) {
          final trailPhotos =
              TrailEntity_.photos.containsElement(value) |
              TrailEntity_.localPhotos.containsElement(value);
          final waypointPhotos =
              WaypointEntity_.photos.containsElement(value) |
              WaypointEntity_.localPhotos.containsElement(value) |
              WaypointEntity_.downloadedPhotos.containsElement(value);
          return _find(_store.box<TrailEntity>(), trailPhotos) != null ||
              _find(_store.box<WaypointEntity>(), waypointPhotos) != null;
        }

        if (isReferenced(path) || isReferenced(media.storedPath(path))) {
          continue;
        }
        media.checkDirectory(p.dirname(path), create: false);
        _deleteFileBestEffort(path);
        unawaited(FileImage(File(path)).evict());
      } catch (error) {
        debugPrint('Unable to prune an unused offline photo: $error');
      }
    }
  }

  Future<({String? json, OfflineNavigationWarning? warning})> _navigation(
    Trail trail,
    _OfflineSnapshot? previous,
    _DownloadScope scope,
    List<Subcategory> subcategories,
    void Function() check,
  ) async {
    final points = trail.expand?.gpx?.allPoints;
    if (points == null || points.length < 2) return (json: null, warning: null);
    final old = previous?.trail;
    final costing = costingForTrail(trail, subcategories: subcategories);
    try {
      final res = await _api.post<Map<String, dynamic>>(
        '${scope.base}/valhalla/navigate',
        data: {'shape': buildNavShape(points), 'costing': costing},
        options: Options(followRedirects: false),
        cancelToken: scope.token,
      );
      final response = NavigateResponse.fromJson(res.data!);
      if (res.statusCode == 200 && _validNavigation(response)) {
        return (json: jsonEncode(response.toJson()), warning: null);
      }
    } catch (_) {
      check();
    }
    if (old == null) return (json: null, warning: null); // First download.
    if (_workingNavigation(old.navCacheJson) == null) {
      return (json: null, warning: OfflineNavigationWarning.unavailable);
    }
    final oldCosting = costingForCategory(
      category: previous!.category,
      subcategoryId: old.subcategoryRecordId,
      subcategories: subcategories,
    );
    // Do not infer a match from the new HTTP payload's title or timestamps,
    // nor from downsampled points which can miss a changed GPX segment.
    if (oldCosting == costing && old.gpxData != null) {
      if (old.gpxData == trail.expand?.gpxData) {
        return (json: old.navCacheJson, warning: OfflineNavigationWarning.kept);
      }
      try {
        final gpx = await compute(parseGpxSafely, old.gpxData!);
        final before = gpx.allPoints;
        if (before.length == points.length &&
            Iterable<int>.generate(points.length).every(
              (i) =>
                  before[i].lat == points[i].lat &&
                  before[i].lon == points[i].lon,
            )) {
          return (
            json: old.navCacheJson,
            warning: OfflineNavigationWarning.kept,
          );
        }
      } catch (_) {
        // A corrupt old track cannot prove equal route inputs.
      }
    }
    throw TrailDownloadFailure.routeUnavailable;
  }

  _OfflineSnapshot? _snapshot(String id) {
    final trail = _find(_store.box<TrailEntity>(), TrailEntity_.id.equals(id));
    return trail == null ? null : _OfflineSnapshot(trail);
  }
}

T? _find<T>(Box<T> box, Condition<T> condition) {
  final query = box.query(condition).build();
  try {
    return query.findFirst();
  } finally {
    query.close();
  }
}

bool _validNavigation(NavigateResponse response) =>
    response.shape.length >= 2 &&
    response.shape.every(
      (point) =>
          point.length >= 2 && point[0].abs() <= 90 && point[1].abs() <= 180,
    ) &&
    response.maneuvers.isNotEmpty &&
    response.maneuvers.every(
      (step) =>
          step.beginShapeIndex >= 0 &&
          step.beginShapeIndex < response.shape.length,
    );

NavigateResponse? _workingNavigation(String? json) {
  if (json == null) return null;
  try {
    final response = NavigateResponse.fromJson(jsonDecode(json));
    return _validNavigation(response) ? response : null;
  } catch (_) {
    return null;
  }
}

class _OfflineSnapshot {
  _OfflineSnapshot(this.trail)
    : waypoints = {for (final item in trail.waypoints) item.id: item},
      category = trail.category.target?.toModel();

  final TrailEntity trail;
  final Map<String, WaypointEntity> waypoints;
  final Category? category;

  bool get hasQueuedPicks =>
      trail.localPhotos.isNotEmpty ||
      waypoints.values.any((point) => point.localPhotos.isNotEmpty);
}

bool _sameSnapshot(_OfflineSnapshot? before, _OfflineSnapshot? current) {
  if (before == null || current == null) return before == current;
  final a = before.trail;
  final b = current.trail;
  if (a.obxId != b.obxId ||
      a.updated != b.updated ||
      a.gpxData != b.gpxData ||
      a.navCacheJson != b.navCacheJson ||
      a.owner != b.owner ||
      a.localId != b.localId ||
      a.syncState != b.syncState ||
      a.categoryRecordId != b.categoryRecordId ||
      a.subcategoryRecordId != b.subcategoryRecordId ||
      before.category != current.category ||
      !listEquals(a.photos, b.photos) ||
      !listEquals(a.localPhotos, b.localPhotos) ||
      before.waypoints.length != current.waypoints.length) {
    return false;
  }
  return before.waypoints.entries.every((entry) {
    final old = entry.value;
    final now = current.waypoints[entry.key];
    return now != null &&
        old.obxId == now.obxId &&
        old.updated == now.updated &&
        old.localKey == now.localKey &&
        listEquals(old.localPhotos, now.localPhotos) &&
        listEquals(old.downloadedPhotos, now.downloadedPhotos) &&
        listEquals(old.photos, now.photos);
  });
}

class _DownloadScope {
  _DownloadScope(this.store, this.api, this.token, this.account, this.isCurrent)
    : base = api.options.baseUrl;

  final Store store;
  final Dio api;
  final CancelToken token;
  final String? account;
  final bool Function()? isCurrent;
  final String base;

  void check({required bool requireAccount}) {
    if (token.isCancelled) throw token.cancelError!;
    if (api.options.baseUrl != base || isCurrent?.call() == false) {
      throw TrailDownloadFailure.changed;
    }
    if (!requireAccount && account == null) return;
    final user = store.box<UserEntity>().getAll().firstOrNull;
    if (user == null ||
        user.id != account ||
        '${normalizeServerUrl(user.serverUrl)}/api/v1' != base) {
      throw TrailDownloadFailure.changed;
    }
  }
}
