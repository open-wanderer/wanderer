import 'dart:async';
import 'dart:io';
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/deferred_photo_session_provider.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/profile_trails_provider.dart';
import 'package:wanderer/provider/trail/local_trail_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/provider/trail/trail_save_provider.dart';
import 'package:wanderer/provider/waypoint/waypoint_provider.dart';
import 'package:wanderer/store/current_account.dart';
import 'package:wanderer/util/trail/form_data.dart';
import 'package:wanderer/util/local/id.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/store/photo_queue_upgrade.dart';
import 'package:wanderer/store/app_photo_paths.dart';
import 'package:wanderer/store/local_trail_store.dart';
import 'package:wanderer/util/local/sync_backoff.dart';

part 'trail_sync_provider.g.dart';

typedef EditorSaveScope = ({
  Store store,
  String account,
  String actor,
  String base,
  Dio client,
  int epoch,
});

typedef _DrainScope = EditorSaveScope;

typedef _CaptureRetry = ({
  _DrainScope scope,
  int rowId,
  String trailId,
  Map<int, String> waypointIds,
  int order,
  bool afterEdit,
});

class _CaptureEditLease {
  _CaptureEditLease(this.serverId);

  final String serverId;
  _CaptureRetry? retry;

  void park(_CaptureRetry request) {
    if (request.trailId == serverId && (retry?.order ?? -1) < request.order) {
      retry = request;
    }
  }
}

typedef CaptureHandoff = ({
  CaptureRowKey row,
  String serverId,
  List<Waypoint> waypoints,
});

/// What [TrailSync.deleteUnsynced] did, so the caller cannot confuse a
/// refusal with a completion.
enum UnsyncedDeleteResult {
  /// The local row (and, if it carried one, the server copy) were deleted.
  deleted,

  /// Refused: [localId] is currently mid-drain. Nothing was touched.
  blockedInFlight,

  /// Refused: the row already carries a server id, but the DELETE request
  /// never reached a server. A connection is needed before this trail can
  /// be deleted. Nothing was touched.
  needsConnection,

  /// Refused: either the signed-in account could not be resolved, the
  /// server id was rejected as an unsafe path segment, or the server
  /// DELETE failed for a reason other than "already gone" or "offline".
  /// Nothing was touched.
  failed,
}

/// The local ids of trails whose upload is currently draining, shared
/// across every trigger (app foreground, connectivity regained, cold
/// start, manual retry) exactly like `DownloadingTrailIds` shares download
/// state across its own entry points. `keepAlive` so an in-flight drain
/// survives whichever widget happens to rebuild or unmount mid-upload.
///
/// The KEY is the local id, not the server `id` -- a trail mid-drain may
/// still have no server id at all (pre-create) or one assigned moments ago
/// (post-create, pre-waypoints), so only the local id is stable across the
/// whole resume-from-step sequence.
@Riverpod(keepAlive: true)
class TrailSync extends _$TrailSync {
  /// Whole-drain re-entrancy guard, separate from the per-trail [state] set.
  /// Both the app-foreground and connectivity-regained triggers
  /// (`main.dart`) can fire within milliseconds of each other on a flaky
  /// reconnect; without this a second call to [drainIfOnline] would start a
  /// second pass over the same candidate list while the first is still
  /// mid-flight.
  bool _draining = false;

  /// Set when [drainIfOnline] is called while a pass is already running, so
  /// the running pass loops once more instead of dropping the request.
  ///
  /// Without it, [retry] reset a row's backoff and then did nothing visible:
  /// `_draining` is a WHOLE-drain guard, not a per-trail one, so tapping
  /// "Upload failed · Tap to retry" while any OTHER trail was uploading
  /// returned immediately, and the reset row sat there until the next
  /// foreground or connectivity trigger happened to fire.
  bool _rerunRequested = false;
  int _retryOrder = 0;
  final _retries = <String, _CaptureRetry>{};
  final _activeCaptures = <CaptureRowKey>{};
  final _editingCaptures = <CaptureRowKey, _CaptureEditLease>{};

  bool isCaptureDraining(CaptureRowKey row) => _activeCaptures.contains(row);
  bool isCaptureEditLeased(CaptureRowKey row) =>
      _editingCaptures.containsKey(row);

  EditorSaveScope? editorSaveScope() {
    if (!ref.mounted) return null;
    final scope = _scope(ref.read(objectBoxProvider));
    final user = ref.read(authProvider).value;
    return scope != null &&
            user != null &&
            user.id == scope.account &&
            user.actorId == scope.actor &&
            '${user.serverUrl.replaceFirst(RegExp(r'/+$'), '')}/api/v1' ==
                scope.base
        ? scope
        : null;
  }

  /// The editor holds this exclusion across the stamped save and local
  /// reconciliation. A selected-but-not-admitted drain must skip the row.
  VoidCallback? tryLeaseCaptureEdit(CaptureRowKey row, String serverId) {
    final live = row.store.box<TrailEntity>().get(row.obxId);
    if (_scope(row.store)?.account != row.owner ||
        live == null ||
        !row.matches(live) ||
        isLocalId(serverId) ||
        live.id != serverId ||
        isCaptureDraining(row) ||
        isCaptureEditLeased(row)) {
      return null;
    }
    final lease = _CaptureEditLease(serverId);
    _editingCaptures[row] = lease;
    return () => _releaseEditLease(row, lease);
  }

  void _releaseEditLease(CaptureRowKey key, _CaptureEditLease lease) {
    if (!identical(_editingCaptures[key], lease)) return;
    _editingCaptures.remove(key);
    final retry = lease.retry;
    if (retry == null || _scope(key.store) != retry.scope) return;
    final deferred = (
      scope: retry.scope,
      rowId: retry.rowId,
      trailId: retry.trailId,
      waypointIds: retry.waypointIds,
      order: retry.order,
      afterEdit: true,
    );
    final live = key.store.box<TrailEntity>().get(key.obxId);
    if (live == null ||
        !key.matches(live) ||
        !_matchesRetry(live, key.localId, deferred)) {
      return;
    }
    if ((_retries[key.localId]?.order ?? -1) > deferred.order) return;
    _retries[key.localId] = deferred;
    unawaited(
      drainIfOnline().catchError((Object error, StackTrace stack) {
        debugPrint('Queued capture retry after edit failed: $error\n$stack');
      }),
    );
  }

  /// Memoizes the server id a completed upload retired a local row into,
  /// keyed on `localId`, so a still-mounted create/edit or detail screen for
  /// that trail can still reach it after [retireUploadedLocalTrail] removes
  /// the row -- there are no ObjectBox `Query.watch()` streams
  /// anywhere in this app, so this memo is the only surviving handle.
  ///
  /// Each entry stores the owning `accountId` alongside the server id.
  /// `trailSyncProvider` is deliberately excluded from
  /// `accountScopedProviders` (`account_scope_invalidation.dart`) so an
  /// in-flight drain survives an account switch -- which also means this
  /// memo survives one, and without the account guard [serverIdForRetired]
  /// would let account B resolve account A's server id and post an edit to
  /// A's trail.
  ///
  /// Bounded to 64 entries, oldest evicted first (Dart `Map` preserves
  /// insertion order) -- a long session that uploads many trails must not
  /// grow this without bound on a `keepAlive` notifier.
  final _retiredServerIds =
      <
        String,
        ({
          String accountId,
          String serverId,
          _DrainScope scope,
          CaptureHandoff capture,
        })
      >{};

  /// Records that [localId]'s upload retired into [serverId], owned by
  /// [accountId]. Evicts the oldest entry once the memo exceeds 64 rows.
  void _rememberRetiredServerId(
    String localId,
    String serverId,
    CaptureRowKey row,
    _DrainScope scope,
    List<Waypoint> waypoints,
  ) {
    _retiredServerIds[localId] = (
      accountId: row.owner,
      serverId: serverId,
      scope: scope,
      capture: (row: row, serverId: serverId, waypoints: waypoints),
    );
    while (_retiredServerIds.length > 64) {
      _retiredServerIds.remove(_retiredServerIds.keys.first);
    }
  }

  /// The server id [localId]'s row was retired into, or null when there is
  /// no such entry, no account is currently signed in, or the signed-in
  /// account does not match the one that captured it.
  ///
  /// Re-reads `currentAccountId(objectBoxProvider)` fresh at the point of
  /// use rather than a cached field -- a stale cached id here is
  /// exactly the cross-account leak the account check exists to prevent. A
  /// mismatch is refused and logged rather than silently returning null
  /// indistinguishably from "nothing memoized".
  String? serverIdForRetired(String localId) {
    final store = ref.read(objectBoxProvider);
    final accountId = currentAccountId(store);
    if (accountId == null) return null;

    final entry = _retiredServerIds[localId];
    if (entry == null) return null;
    if (entry.accountId != accountId ||
        !identical(entry.capture.row.store, store) ||
        _scope(store)?.base != entry.scope.base) {
      debugPrint(
        'trail_sync_provider: serverIdForRetired("$localId") refused -- '
        'memoized for a different account',
      );
      return null;
    }
    return entry.serverId;
  }

  /// Unlike an ID for a detail redirect, a handoff authorizes an editor to
  /// address individual children. It is valid only in the producing session.
  CaptureHandoff? captureHandoff(String localId) {
    final entry = _retiredServerIds[localId];
    if (entry == null) return null;
    final store = ref.read(objectBoxProvider);
    return identical(entry.capture.row.store, store) &&
            _scope(store) == entry.scope
        ? entry.capture
        : null;
  }

  @override
  Set<String> build() => {};

  /// The single entry point every trigger calls.
  ///
  /// When (and only when) there are due candidates, refreshes
  /// [onlineStatusProvider] and bails out when it reports offline --
  /// mandatory, not defensive: `OnlineStatus.build()` is optimistic
  /// (`true`), settles only from ordinary request/response traffic, and
  /// trusting it at a cold moment already shipped a bug once. With an empty
  /// queue no probe fires at all (this runs on every app resume).
  /// A call arriving while a pass is already running is REMEMBERED, not
  /// dropped: it sets [_rerunRequested] so the running pass loops once more
  /// and picks up whatever changed. Returning immediately was what made
  /// [retry] a silent no-op whenever any other trail happened to be
  /// uploading.
  Future<void> drainIfOnline() async {
    if (_draining) {
      _rerunRequested = true;
      return;
    }
    _draining = true;
    final swept = <_DrainScope>{};
    try {
      do {
        // Cleared BEFORE the pass, so a request arriving mid-pass is honoured
        // by the next iteration rather than being cleared away by this one.
        _rerunRequested = false;
        await _drainPass(swept);
      } while (_rerunRequested);
    } finally {
      _draining = false;
      _rerunRequested = false;
      _retries.clear();
    }
  }

  _DrainScope? _scope(Store store) {
    if (!ref.mounted || !identical(ref.read(objectBoxProvider), store)) {
      return null;
    }
    final user = store.box<UserEntity>().getAll().firstOrNull;
    if (user == null || user.actorId.isEmpty) return null;
    final client = ref.read(apiProvider);
    final base = client.options.baseUrl;
    if (base != '${user.serverUrl.replaceFirst(RegExp(r'/+$'), '')}/api/v1' ||
        ref.read(deferredPhotoSessionProvider).blocksAccount(base, user.id)) {
      return null;
    }
    return (
      store: store,
      account: user.id,
      actor: user.actorId,
      base: base,
      client: client,
      epoch: ref.read(apiProvider.notifier).sessionEpoch,
    );
  }

  /// Consume manual requests once, including offline or stale requests. A
  /// new automatic pass never inherits their permission to bypass a journal.
  Future<void> _drainPass(Set<_DrainScope> swept) async {
    final retries = Map.of(_retries);
    _retries.clear();
    final store = ref.read(objectBoxProvider);
    final scope = _scope(store);
    if (scope == null) return;
    bool current() => _scope(store) == scope;
    final session = PhotoWriteSession(
      scope.client,
      currentEpoch: () => current() ? scope.epoch : -1,
    );
    final documents = await getApplicationDocumentsDirectory();
    if (!current()) return;
    await upgradePhotoQueue(store, documents: documents);
    if (!current()) return;
    final now = ref.read(photoQueueClockProvider);
    final manual = <String, _CaptureRetry>{};
    final candidates = <String, TrailEntity>{};
    for (final entry in retries.entries) {
      final request = entry.value;
      if (request.scope != scope) continue;
      final row = store.box<TrailEntity>().get(request.rowId);
      if (row == null || !_matchesRetry(row, entry.key, request)) continue;
      candidates[entry.key] = row;
      manual[entry.key] = request;
    }
    for (final row in selectDrainCandidates(
      store,
      accountId: scope.account,
      now: now(),
    )) {
      final localId = row.localId;
      if (localId != null) candidates.putIfAbsent(localId, () => row);
    }
    candidates.removeWhere(
      (_, row) => hasKeylessPendingWaypoint(
        row.waypoints
            .map((point) => (id: point.id, localKey: point.localKey))
            .toList(),
      ),
    );

    final journal = ref.read(photoMutationServiceProvider);
    final scan = await journal.scanStandalone(
      scope.actor,
      serverBaseUrl: scope.base,
    );
    if (!current()) return;
    final online =
        (candidates.isNotEmpty || scan.due) &&
        await ref.read(onlineStatusProvider.notifier).refreshScoped(current);
    // Reclaim local parts whether or not uploads are due/reachable. Do this
    // before the drain can acknowledge and remove the last eligible journal.
    if (current() && scan.hasJournals && swept.add(scope)) {
      try {
        await journal.sweepOrphanCopies(
          scope.actor,
          serverBaseUrl: scope.base,
          isCurrent: current,
        );
      } catch (error, stack) {
        debugPrint(
          'trail_sync_provider: orphan copy sweep failed: $error\n$stack',
        );
      }
    }
    if (!online || !current()) return;
    if (scan.due) {
      try {
        final standalone = await journal.drain(
          scope.actor,
          serverBaseUrl: scope.base,
          isCurrent: current,
          sweep: false,
        );
        _reportPhotoRejections(standalone.rejectedCount);
      } catch (error, stack) {
        debugPrint(
          'trail_sync_provider: standalone photo drain failed: $error\n$stack',
        );
      }
    }
    // Keep captures sequential so no other row can inherit a manual bypass.
    for (final entry in candidates.entries) {
      if (!current()) return;
      await _drainOne(
        store,
        entry.value,
        scope,
        documents.path,
        session,
        journal,
        retry: manual[entry.key],
        now: now,
        current: current,
      );
    }
  }

  bool _canRetry(TrailEntity row) =>
      row.syncState == TrailSyncState.pending ||
      row.syncState == TrailSyncState.uploading ||
      row.syncState == TrailSyncState.failed;

  Map<int, String> _waypointStamps(TrailEntity row) => {
    for (final child in row.waypoints) child.obxId: child.id,
  };

  bool _matchesRetry(TrailEntity row, String localId, _CaptureRetry request) =>
      row.obxId == request.rowId &&
      row.owner == request.scope.account &&
      row.localId == localId &&
      row.id == request.trailId &&
      _canRetry(row) &&
      (!request.afterEdit ||
          mapEquals(request.waypointIds, _waypointStamps(row)));

  /// Implements the resume-from-step for a single trail.
  ///
  /// Guards on the entity having a [TrailEntity.localId] (nothing to key
  /// the in-flight set or the photo directory on otherwise), adds it to the
  /// in-flight set, marks the row `uploading`, then replays whichever steps
  /// of `PUT /tag` -> `PUT /trail/form` -> `PUT /waypoint` have not
  /// completed yet.
  Future<void> _drainOne(
    Store store,
    TrailEntity candidate,
    _DrainScope scope,
    String documentsPath,
    PhotoWriteSession session,
    PhotoMutationService journal, {
    required _CaptureRetry? retry,
    required DateTime Function() now,
    required bool Function() current,
  }) async {
    final localId = candidate.localId;
    if (localId == null) return;
    if (!current()) return;
    final accountId = scope.account;
    final authorId = scope.actor;
    final box = store.box<TrailEntity>();
    final rowKey = (
      store: store,
      obxId: candidate.obxId,
      owner: accountId,
      localId: localId,
    );
    if (_editingCaptures[rowKey] case final lease?) {
      // A lease can start during a previously admitted Retry's health probe.
      // It must park just like a tap that arrived while the lease was held.
      if (retry != null) lease.park(retry);
      return;
    }
    final queued = _retries[localId];
    if (queued != null &&
        queued.afterEdit &&
        queued.order > (retry?.order ?? -1) &&
        queued.scope == scope &&
        queued.rowId == candidate.obxId &&
        queued.trailId == candidate.id) {
      // Release already scheduled newer work for this same row. Don't
      // consume an older selected candidate ahead of the parked tap.
      return;
    }
    if (!_activeCaptures.add(rowKey)) return;
    bool owns(TrailEntity row) => rowKey.matches(row);
    bool eligible(TrailEntity row) =>
        owns(row) &&
        (retry != null
            ? _matchesRetry(row, localId, retry)
            : isDrainDue(row, now()));
    try {
      // The exact claim precedes the upload snapshot, not the candidate scan.
      final entity = box.get(candidate.obxId);
      if (entity == null || !eligible(entity)) return;
      // A corrupt child cannot be stamped; don't spend a retry attempt.
      if (hasKeylessPendingWaypoint(
        entity.waypoints.map((w) => (id: w.id, localKey: w.localKey)).toList(),
      )) {
        debugPrint(
          'trail_sync_provider: "$localId" has a keyless pending waypoint; '
          'skipping without recording a failed attempt',
        );
        return;
      }
      state = {...state, localId};
      if (!markTrailUploading(
        store,
        localId,
        accepts: eligible,
        manual: retry != null,
      )) {
        return;
      }

      final trailModel = entity.toModel();
      final directory = unsyncedTrailPhotoDir(
        documentsPath,
        accountId,
        localId,
      );
      List<String> sources(Iterable<String> paths) =>
          ownedUnsyncedPhotoPaths(documentsPath, directory, paths);
      session.check();
      var serverTrailId = entity.id;
      var hasPendingPhotos = false;
      var madeProgress = false;
      DateTime? nextPhotoAttempt;

      bool live(TrailEntity row) =>
          owns(row) &&
          row.id == serverTrailId &&
          row.syncState == TrailSyncState.uploading;
      TrailEntity? fresh() {
        if (!current()) return null;
        final row = box.get(candidate.obxId);
        return row != null && live(row) ? row : null;
      }

      void observe(PhotoMutationResult result) {
        _reportPhotoRejections(result.rejectedCount);
        hasPendingPhotos |= result.pending;
        madeProgress |= result.madeProgress;
        final due = result.nextAttemptAt;
        if (result.pending &&
            due != null &&
            (nextPhotoAttempt == null || due.isBefore(nextPhotoAttempt!))) {
          nextPhotoAttempt = due;
        }
      }

      // Step 2: create the trail itself, only when it has not already been
      // created by a prior partial attempt.
      if (isLocalId(entity.id)) {
        final resolvedTags = await ref
            .read(trailSaveProvider.notifier)
            .resolveTags(trailModel.expand?.tags ?? const [], session: session);
        final trailToSend = trailModel.copyWith(
          author: authorId,
          tags: resolvedTags.map((t) => t.id!).toList(),
        );
        if (fresh() == null) return;

        final response = await photoMetadataWrite(
          session.api.put(
            session.route('/trail/form'),
            data: trailToSend.toFormData(isCreate: true),
            queryParameters: {'expand': 'category,tags,author'},
          ),
          trailToSend.toJson(),
        );
        // Commits the instant the server accepted the create,
        // BEFORE any waypoint upload starts below. There is no server-side
        // idempotency key, so a crash between "server accepted" and "id
        // persisted" is exactly what produces a duplicate trail.
        //
        // The id and photo list are pulled straight off the raw body rather
        // than out of `Trail.fromJson` below, because "the server accepted the
        // create" and "the client could deserialize the response" are
        // different events. An unexpected body shape, a schema change or a
        // null where the freezed model requires non-null throws in
        // `fromJson` -- and the id would never have been persisted, so the
        // next drain pass would `PUT /trail/form` again and create a SECOND
        // trail with no way to reconcile the two.
        //
        // The photo list rides along in the same transaction so that a drain
        // RESUMING at step 3 or 4 finds a truthful `photos` column. It used
        // to find `[]` -- the value `TrailEntity.fromModel` leaves behind --
        // and step 4 persisted that emptiness before deleting the on-disk
        // copies.
        final rawBody = response;
        final rawId = rawBody['id'];
        if (rawId is String && rawId.isNotEmpty) {
          final rawPhotos = rawBody['photos'];
          // `rawId` is deliberately NOT validated through
          // `recordIdDirSegment` here, before it is ever persisted: a throw
          // at this point means the id is never persisted, so the NEXT drain
          // pass sees `isLocalId(entity.id) == true` again and issues a
          // second `PUT /trail/form` -- creating exactly the duplicate trail
          // this file's step 2 exists to prevent. Validation happens at
          // every REQUEST site instead
          // (`deleteUnsynced`'s `recordIdDirSegment(serverId)`,
          // `trail_save_provider.dart`'s `deleteTrail`), where a rejected id
          // only aborts that one request rather than corrupting the row's
          // resume state.
          final stamped = writeServerTrailId(
            store,
            localId: localId,
            serverId: rawId,
            resolvedTags: resolvedTags,
            serverPhotoFilenames: rawPhotos is List
                ? rawPhotos.whereType<String>().toList()
                : null,
            accepts: live,
          );
          if (!stamped) return;
          serverTrailId = rawId;
        } else {
          throw const FormatException('Missing committed trail ID');
        }

        madeProgress = true;
      }

      final route = fresh();
      if (route == null) return;
      final waypoints = route.waypoints.toList();
      final routePhotos = await journal.apply(
        target: PhotoTarget.trail(serverTrailId),
        actorId: authorId,
        serverBaseUrl: session.baseUrl,
        existingPhotos: _serverPhotos(route.photos),
        existingPhotosAreAuthoritative: false,
        capture: QueuedPhotoWrite(
          directory: directory,
          isCurrent: () => fresh() != null,
          currentSources: () => sources(fresh()?.localPhotos ?? const []),
          retry: retry?.trailId == serverTrailId,
          persistReceipt: (result) => writeServerTrailId(
            store,
            localId: localId,
            serverId: serverTrailId,
            serverPhotoFilenames: result.photos,
            completedPhotoPaths: sources(result.completedPaths),
            accepts: live,
          ),
        ),
      );
      observe(routePhotos);
      if (routePhotos.dropped) throw StateError('Photo target is unavailable');

      // Step 3: create missing waypoints and resume their pending photos.
      for (final waypointEntity in waypoints) {
        final waypointLocalKey = waypointEntity.localKey ?? waypointEntity.id;
        var waypointId = waypointEntity.id;
        bool samePoint(WaypointEntity point) =>
            point.obxId == waypointEntity.obxId &&
            (point.localKey ?? point.id) == waypointLocalKey &&
            point.id == waypointId;
        WaypointEntity? freshPoint() =>
            fresh()?.waypoints.where(samePoint).firstOrNull;
        final point = freshPoint();
        if (point == null) continue; // A removed child is not a new waypoint.
        if (isLocalId(waypointId) || waypointId.isEmpty) {
          final response = await ref
              .read(waypointSaveProvider.notifier)
              .createMetadata(
                point.toModel(),
                authorId: authorId,
                trailId: serverTrailId,
                session: session,
              );
          final rawId = response['id'];
          if (rawId is! String || rawId.isEmpty) {
            throw const FormatException('Missing committed waypoint ID');
          }
          final rawPhotos = response['photos'];
          final stamped = writeServerWaypointId(
            store,
            localId: localId,
            waypointLocalKey: waypointLocalKey,
            serverWaypointId: rawId,
            serverPhotoFilenames: rawPhotos is List
                ? rawPhotos.whereType<String>().toList()
                : const [],
            accepts: (row, child) => live(row) && samePoint(child),
          );
          if (!stamped) continue;
          waypointId = rawId;
          madeProgress = true;
        }
        final stampedPoint = freshPoint();
        if (stampedPoint == null) continue;
        final result = await journal.apply(
          target: PhotoTarget.waypoint(waypointId),
          actorId: authorId,
          serverBaseUrl: session.baseUrl,
          existingPhotos: _serverPhotos(stampedPoint.photos),
          existingPhotosAreAuthoritative: false,
          capture: QueuedPhotoWrite(
            directory: directory,
            isCurrent: () => freshPoint() != null,
            currentSources: () =>
                sources(freshPoint()?.localPhotos ?? const []),
            retry: retry?.waypointIds[waypointEntity.obxId] == waypointId,
            persistReceipt: (result) => writeServerWaypointId(
              store,
              localId: localId,
              waypointLocalKey: waypointLocalKey,
              serverWaypointId: waypointId,
              serverPhotoFilenames: result.photos,
              completedPhotoPaths: sources(result.completedPaths),
              accepts: (row, child) => live(row) && samePoint(child),
            ),
          ),
        );
        if (result.confirmedDeleted && freshPoint() != null) {
          final removed = removeQueuedWaypoint(
            store,
            accountId: accountId,
            trailId: serverTrailId,
            waypointId: waypointId,
          );
          final remaining = fresh();
          final kept = remaining == null
              ? <String>{}
              : sources([
                  ...remaining.localPhotos,
                  for (final point in remaining.waypoints) ...point.localPhotos,
                ]).toSet();
          for (final sources in removed) {
            await deleteUnsyncedPhotoFiles(
              accountId,
              sources.localId,
              sources.paths.where(
                (path) => !kept.contains(resolveStoredPhotoPath(path)),
              ),
            );
          }
          madeProgress = true;
          continue;
        }
        observe(result);
        if (result.dropped) throw StateError('Photo target is unavailable');
      }

      if (fresh() == null) return;
      void keepPending() {
        recordPendingPhotos(
          store,
          localId,
          accountId: accountId,
          madeProgress: madeProgress,
          now: now(),
          backoff: syncBackoffDelay,
          accepts: live,
          photoNextAttemptAt: nextPhotoAttempt,
        );
        ref.invalidate(localTrailProvider(localId));
      }

      if (hasPendingPhotos) {
        keepPending();
        return;
      }

      // Step 4: full success. The capture row has done its job and is
      // retired here: an uploaded trail is reachable through the SERVER
      // entry, not through a
      // retained device row; the hiker downloads it like any other trail
      // to have it offline again.
      //
      // Retiring in the same statement that proves the upload finished is
      // what makes the post-delete orphan structurally impossible. There
      // is no "synced but still local" row for a later delete to leave
      // behind, and no window in which a crash between "marked synced"
      // and "row removed" could strand one -- the row either still exists
      // and is still resumable, or it is gone.
      //
      // This also retires step 2's photo-list reasoning: the row's
      // `photos` column no longer has to survive anything, because the
      // row does not.
      bool hasReceipt(PhotoTarget target) => journal.hasCaptureReceipt(
        target,
        actorId: authorId,
        base: session.baseUrl,
        documents: documentsPath,
        directory: directory,
      );
      List<Waypoint> confirmedWaypoints = const [];
      final retirement = retireUploadedLocalTrail(
        store,
        localId,
        accountId: accountId,
        obxId: entity.obxId,
        expectedServerId: serverTrailId,
        onRetiring: (row) {
          confirmedWaypoints = List.unmodifiable(
            row.waypoints.map((point) => point.toModel()),
          );
        },
        hasPhotoWork: (row) =>
            sources(row.localPhotos).isNotEmpty ||
            hasReceipt(PhotoTarget.trail(row.id)) ||
            row.waypoints.any(
              (point) =>
                  sources(point.localPhotos).isNotEmpty ||
                  hasReceipt(PhotoTarget.waypoint(point.id)),
            ),
      );
      final retiredServerId = retirement.serverId;
      if (retiredServerId == null) {
        // A new pick/receipt or child arrived while an earlier step was in
        // flight. The stamped capture is ready to follow up, not to retire.
        if (fresh() != null) {
          madeProgress = true;
          keepPending();
        }
        return;
      }
      _rememberRetiredServerId(
        localId,
        retiredServerId,
        rowKey,
        scope,
        confirmedWaypoints,
      );
      // The remove branch runs only when `savedByUserIds` is
      // empty, so nothing holds this trail offline any more -- but
      // `library/<serverId>/` may still exist from when something did, and
      // the row that was removed held the only paths into it. Reclaim it
      // here, mirroring `deleteUnsynced`'s `removed` branch. On the demote
      // branch the row is kept as an ordinary downloaded row and those files
      // are still its photos, so it is deliberately left alone.
      if (retirement.rowRemoved) {
        await _deleteLibraryDirBestEffort(retiredServerId);
      }
      // A hiker sitting on `/trail/local/<localId>` while the upload
      // completes otherwise keeps rendering a row that no longer exists,
      // with a live Edit button that walks straight into the dead end.
      ref.invalidate(localTrailProvider(localId));
      // Best-effort, and deliberately NOT inside the failure handler's
      // reach: the row is already retired by this line, so an
      // ArgumentError from a malformed localId would otherwise reach
      // `recordDrainFailure`, which would find nothing to write and log a
      // failure for an upload that actually succeeded.
      //
      // Row first, files second: `unsyncedLocalIds` cannot see a retired
      // row, so a directory left behind by a crash between these two
      // lines is reclaimed by `main.dart`'s startup sweep. The reverse
      // order would leave a live row pointing at deleted files.
      await _deletePhotoDirBestEffort(
        accountId,
        localId,
        documentsPath: documentsPath,
      );

      ref.invalidate(trailLibraryProvider);
      if (current()) {
        final user = store.box<UserEntity>().getAll().firstOrNull!;
        ref.invalidate(profileTrailsProvider('@${user.preferredUsername}'));
      }
    } catch (e, st) {
      // Step 5: any thrown failure -- network, parse, or otherwise -- is
      // caught here rather than escaping the notifier. The photo directory
      // is deliberately NOT deleted on failure; the retry still needs it.
      debugPrint('trail_sync_provider: drain failed for "$localId": $e\n$st');
      if (current()) {
        recordDrainFailure(
          store,
          localId: localId,
          now: now(),
          maxAttempts: kMaxSyncAttempts,
          backoff: syncBackoffDelay,
          accepts: (row) =>
              owns(row) && row.syncState == TrailSyncState.uploading,
        );
      }
      // A mounted detail screen must re-read the row's new failed or
      // backed-off state, otherwise its sync section keeps showing a stale
      // pending state with an Upload now button.
      ref.invalidate(localTrailProvider(localId));
    } finally {
      _activeCaptures.remove(rowKey);
      if (ref.mounted && state.contains(localId)) {
        state = {...state}..remove(localId);
      }
    }
  }

  void _reportPhotoRejections(int count) {
    if (count == 0) return;
    var locale = ref.read(localeProvider) ?? PlatformDispatcher.instance.locale;
    if (!AppLocalizations.supportedLocales.any(
      (supported) => supported.languageCode == locale.languageCode,
    )) {
      locale = const Locale('en');
    }
    ref
        .read(toastProvider.notifier)
        .add(
          ToastMessage(
            type: ToastType.warning,
            icon: FontAwesomeIcons.circleExclamation,
            text: lookupAppLocalizations(locale).photo_copy_failed_toast(count),
          ),
        );
  }

  /// Deletes [accountId]'s [localId] unsynced photo directory, swallowing
  /// and logging any failure.
  ///
  /// `deleteUnsyncedPhotoDir` swallows filesystem errors but evaluates
  /// `unsyncedTrailPhotoDir` -- and therefore the `^local-\d+-\d+$`/
  /// `recordIdDirSegment` validation on BOTH segments -- outside its
  /// own try, on purpose, so a malformed id is a loud caller bug. Neither of
  /// this notifier's two call sites can act on that ArgumentError, and both
  /// run AFTER the row has already been deleted or marked synced, so both
  /// need it to degrade rather than escape into a button callback.
  Future<void> _deletePhotoDirBestEffort(
    String accountId,
    String localId, {
    String? documentsPath,
  }) async {
    try {
      await deleteUnsyncedPhotoDir(
        accountId,
        localId,
        documentsPath: documentsPath,
      );
    } catch (e, st) {
      debugPrint(
        'trail_sync_provider: photo dir cleanup failed for "$localId": '
        '$e\n$st',
      );
    }
  }

  /// Deletes `library/<serverId>/` -- the downloaded-photo directory keyed
  /// on the trail's SERVER id -- swallowing and logging any failure.
  ///
  /// Only ever called after [deleteLocalTrailRow] reported
  /// [LocalRowDeleteOutcome.removed], i.e. no account held the row in
  /// `savedByUserIds`. Nothing used to reclaim this directory on the
  /// capture-delete path: `deleteUnsynced` cleaned only
  /// `unsynced/<accountId>/<localId>/`, and the row whose `photos` column
  /// held the absolute paths into `library/<serverId>/` had just been
  /// removed, so the whole downloaded photo set (tens of MB) leaked
  /// permanently.
  ///
  /// Best-effort by the same reasoning as [_deletePhotoDirBestEffort]: the
  /// row is already gone by this line, so an I/O error or a
  /// [recordIdDirSegment] rejection must degrade into a leaked directory,
  /// never escape into the delete button's async callback.
  Future<void> _deleteLibraryDirBestEffort(String serverId) async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      // p.join + a whitelisted segment, never interpolation: `serverId`
      // arrives from a response body that a federated or compromised
      // instance controls (`trail_download_service.dart` builds the same
      // path the same way).
      final dir = Directory(
        p.join(appDir.path, 'library', recordIdDirSegment(serverId)),
      );
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (e, st) {
      debugPrint(
        'trail_sync_provider: library dir cleanup failed for "$serverId": '
        '$e\n$st',
      );
    }
  }

  /// One-shot Retry for this exact capture. Only an admitted online pass can
  /// reset the row, and only its own stamped photo jobs can bypass a deadline.
  Future<void> retry(String localId) async {
    final store = ref.read(objectBoxProvider);
    final scope = _scope(store);
    if (scope == null) return;
    final query = store
        .box<TrailEntity>()
        .query(
          TrailEntity_.localId.equals(localId) &
              TrailEntity_.owner.equals(scope.account),
        )
        .build();
    final row = query.findFirst();
    query.close();
    if (row == null || !_canRetry(row)) return;
    final request = (
      scope: scope,
      rowId: row.obxId,
      trailId: row.id,
      waypointIds: _waypointStamps(row),
      order: _retryOrder++,
      afterEdit: false,
    );
    final key = (
      store: store,
      owner: scope.account,
      localId: localId,
      obxId: row.obxId,
    );
    if (_editingCaptures[key] case final lease?) {
      lease.park(request);
      return;
    }
    _retries[localId] = request;
    await drainIfOnline();
  }

  /// The detail screen's explicit Upload for a local draft: promotes it to
  /// pending ([promoteDraftToPending], owner-scoped) and drains.
  ///
  /// Returns whether a draft was promoted. Offline, [drainIfOnline] bails and
  /// the now-pending row uploads on the next connectivity, resume or start
  /// trigger. A double tap is harmless: the second promote is a no-op, and
  /// [drainIfOnline]'s re-entrancy guard holds.
  Future<bool> uploadDraft(String localId) async {
    final store = ref.read(objectBoxProvider);
    // Read fresh, never cached.
    final accountId = currentAccountId(store);
    if (accountId == null) return false;

    final promoted = promoteDraftToPending(
      store,
      localId,
      accountId: accountId,
    );
    // Always, so a stale detail screen re-reads even on a no-op.
    ref.invalidate(localTrailProvider(localId));
    if (promoted) {
      ref.invalidate(trailLibraryProvider);
      final userQuery = store
          .box<UserEntity>()
          .query(UserEntity_.id.equals(accountId))
          .build();
      final userEntity = userQuery.findFirst();
      userQuery.close();
      if (userEntity != null) {
        ref.invalidate(
          profileTrailsProvider('@${userEntity.preferredUsername}'),
        );
      }
      await drainIfOnline();
    }
    return promoted;
  }

  /// Deletes the local row and its photo copies for [localId] --
  /// and, when the row already carries a real server id, the server's copy
  /// too -- classifying every outcome instead of throwing.
  ///
  /// Returns [UnsyncedDeleteResult.blockedInFlight] without doing anything
  /// while [localId] is in [state] -- deletion is blocked while a drain is
  /// in flight, never raced against it.
  ///
  /// The server id is read via [readLocalTrailServerId], never
  /// `readLocalTrail`/`toModel()`: a delete decision must not
  /// depend on the row's cached GPX still parsing. When a server id exists,
  /// it is validated through [recordIdDirSegment] before it reaches the
  /// Dio path -- a rejected id returns
  /// [UnsyncedDeleteResult.failed] without touching the local row.
  ///
  /// A DELETE failure is classified via [resolveServerDeleteOutcome]:
  /// a 404 (the server copy is already gone) still proceeds with the local
  /// delete; an unreachable server returns [UnsyncedDeleteResult.needsConnection]
  /// so the hiker is told to reconnect rather than being offered a
  /// "delete on this device only" escape hatch that would strand a
  /// possibly-public server trail with no device left pointing at it; every
  /// other failure (401, 403, 500, ...) returns
  /// [UnsyncedDeleteResult.failed]. Every branch logs the underlying
  /// exception via [debugPrint].
  ///
  /// [deleteLocalTrailRow]'s owner-scoped write can match no row -- the row
  /// this caller intended to delete may actually be owned by another account
  /// (`savedByUserIds` scoping can hand a non-owning account a
  /// `localId`/non-synced `syncState` that were really someone else's). When it matches nothing, this method skips the photo
  /// directory delete and the provider invalidations entirely -- it never
  /// touches data it was not allowed to touch.
  ///
  /// The no-match branch still reports [UnsyncedDeleteResult.deleted]
  /// in exactly one case -- when the owner-scoped [readLocalTrailServerId]
  /// yielded an id for THIS account and the server DELETE then succeeded (or
  /// 404'd), proving we owned the row and the server copy is gone. That is a
  /// race with the drain, not a scoping failure, and reporting `failed` for it
  /// suppressed the map announcement and route pop. In the cross-account
  /// case the
  /// owner-scoped read returns null, no DELETE is issued, and this still
  /// returns [UnsyncedDeleteResult.failed] having deleted nothing.
  Future<UnsyncedDeleteResult> deleteUnsynced(String localId) async {
    if (state.contains(localId)) return UnsyncedDeleteResult.blockedInFlight;

    final store = ref.read(objectBoxProvider);
    // Read fresh, never cached -- a stale id here is exactly the
    // leak account-scoping exists to prevent.
    final accountId = currentAccountId(store);
    if (accountId == null) {
      debugPrint(
        'trail_sync_provider: deleteUnsynced("$localId") found no signed-in '
        'account; refusing',
      );
      return UnsyncedDeleteResult.failed;
    }

    // Use one documents root for both the discard write and file cleanup.
    // Resolve it before any DELETE or queue changes, then recheck the guards
    // that could have changed while waiting for path_provider.
    final api = ref.read(apiProvider.notifier);
    final epoch = api.sessionEpoch;
    bool ownsDraft() =>
        isOwnDraftRow(store, localId: localId, accountId: accountId);
    final wasDraft = ownsDraft();
    String? documentsPath;
    try {
      documentsPath = (await getApplicationDocumentsDirectory()).path;
    } catch (e, st) {
      debugPrint(
        'trail_sync_provider: photo documents unavailable for "$localId": '
        '$e\n$st',
      );
    }
    if (!ref.mounted) return UnsyncedDeleteResult.failed;
    if (state.contains(localId)) return UnsyncedDeleteResult.blockedInFlight;
    if (currentAccountId(store) != accountId ||
        !identical(api, ref.read(apiProvider.notifier)) ||
        api.sessionEpoch != epoch ||
        (wasDraft && !ownsDraft())) {
      return UnsyncedDeleteResult.failed;
    }

    final serverId = readLocalTrailServerId(
      store,
      localId: localId,
      accountId: accountId,
    );

    // Tracks whether the server copy is provably gone by the
    // time the local row is touched. Only meaningful when `serverId != null`.
    var serverCopyDeleted = false;

    if (serverId != null) {
      final String path;
      try {
        path = '/trail/${recordIdDirSegment(serverId)}';
      } on ArgumentError catch (e) {
        debugPrint(
          'trail_sync_provider: deleteUnsynced("$localId") rejected server '
          'id "$serverId" as an unsafe path segment: $e',
        );
        return UnsyncedDeleteResult.failed;
      }

      try {
        await ref.read(apiProvider).delete(path);
        serverCopyDeleted = true;
      } on DioException catch (e) {
        final outcome = resolveServerDeleteOutcome(
          statusCode: e.response?.statusCode,
          connectionFailed: isConnectionFailure(e),
        );
        debugPrint(
          'trail_sync_provider: deleteUnsynced("$localId") server DELETE '
          'failed: $e (resolved: $outcome)',
        );
        switch (outcome) {
          case ServerDeleteOutcome.abortNeedsConnection:
            return UnsyncedDeleteResult.needsConnection;
          case ServerDeleteOutcome.abortAndReport:
            return UnsyncedDeleteResult.failed;
          case ServerDeleteOutcome.proceedWithLocalDelete:
            // 404: the server already agrees there is nothing left to
            // delete. Fall through to the local delete below.
            serverCopyDeleted = true;
            break;
        }
      }
    }

    final pendingQuery = store
        .box<TrailEntity>()
        .query(
          TrailEntity_.localId.equals(localId) &
              TrailEntity_.owner.equals(accountId),
        )
        .build();
    final pending = pendingQuery.findFirst();
    pendingQuery.close();
    final actorQuery = store
        .box<UserEntity>()
        .query(UserEntity_.id.equals(accountId))
        .build();
    final actorId = actorQuery.findFirst()?.actorId;
    actorQuery.close();
    if (pending != null && actorId != null) {
      final jobs = ref.read(photoMutationServiceProvider);
      if (serverId != null)
        await jobs.drop(PhotoTarget.trail(serverId), actorId);
      for (final waypoint in pending.waypoints) {
        if (!isLocalId(waypoint.id))
          await jobs.drop(PhotoTarget.waypoint(waypoint.id), actorId);
      }
    }
    final rowOutcome = deleteLocalTrailRow(
      store,
      localId,
      accountId: accountId,
      documentsPath: documentsPath,
    );
    if (rowOutcome == LocalRowDeleteOutcome.noMatch) {
      // `deleteLocalTrailRow` is owner-scoped and matched no row for this
      // account -- either the row belongs to another account or it is
      // already gone. Reporting
      // `deleted` here, or running the unscoped recursive photo-dir delete
      // below, is how a no-op row delete turned into destroying another
      // account's un-uploaded photos and a success toast for an operation
      // that touched nothing. Refuse instead: no photo delete, no provider
      // invalidation, no `deleted` result.
      debugPrint(
        'trail_sync_provider: deleteUnsynced("$localId") matched no row '
        'owned by account "$accountId"; nothing was deleted '
        '(serverCopyDeleted: $serverCopyDeleted)',
      );
      // Distinguish "raced" from "not ours". `serverCopyDeleted`
      // can only be true when `readLocalTrailServerId` -- itself owner-scoped
      // -- returned an id for THIS account, so we provably owned the row when
      // the method started and the server copy is now gone. The row vanishing
      // between the DELETE and here is a drain pass or a concurrent tap, not a
      // scoping failure; reporting `failed` toasted an error for a trail the
      // server had already deleted and skipped both the map announcement and
      // the route pop, leaving the map rendering a trail that exists nowhere.
      //
      // This does NOT weaken account scoping: in the cross-account case the
      // localId belongs to another account, the owner-scoped
      // `readLocalTrailServerId` returns
      // null, no DELETE is issued, `serverCopyDeleted` stays false, and this
      // still returns `failed` having touched nothing.
      return serverCopyDeleted
          ? UnsyncedDeleteResult.deleted
          : UnsyncedDeleteResult.failed;
    }

    // `unsyncedTrailPhotoDir` validates the id OUTSIDE
    // `deleteUnsyncedPhotoDir`'s own try, deliberately, so a malformed
    // localId throws an ArgumentError. The row is already gone by this line,
    // so letting that escape into the button's async callback would leave the
    // user with an orphaned photo directory and an unexplained failure. Match
    // the sweep's best-effort discipline instead.
    if (documentsPath != null) {
      await _deletePhotoDirBestEffort(
        accountId,
        localId,
        documentsPath: documentsPath,
      );
    }

    // The row was the ONLY handle on `library/<serverId>/` --
    // `entity.photos` held the absolute paths into it and there is no
    // `library/` sweep anywhere in the app. Reclaim it here, and ONLY on the
    // `removed` branch: on `demotedStillHeld` another account still holds
    // the trail in its offline library and those files are its photos.
    if (rowOutcome == LocalRowDeleteOutcome.removed && serverId != null) {
      await _deleteLibraryDirBestEffort(serverId);
    }

    ref.invalidate(trailLibraryProvider);
    final userEntity = store.box<UserEntity>().getAll().firstOrNull;
    if (userEntity != null) {
      ref.invalidate(profileTrailsProvider('@${userEntity.preferredUsername}'));
    }

    return UnsyncedDeleteResult.deleted;
  }

  /// The guarded entry for the detail screen's Discard of a local draft.
  ///
  /// The row is re-read at execution time ([isOwnDraftRow]), so a row that was
  /// promoted, uploaded or switched account in the meantime is never deleted
  /// through this door. [deleteUnsynced] does the row, photo-dir and
  /// list-provider work exactly as the menu's delete does. A draft has no
  /// server id, so no network call is made.
  Future<bool> discardDraft(String localId) async {
    final store = ref.read(objectBoxProvider);
    // Read fresh, never cached.
    final accountId = currentAccountId(store);
    if (accountId == null) return false;

    if (!isOwnDraftRow(store, localId: localId, accountId: accountId)) {
      debugPrint(
        'trail_sync_provider: discardDraft("$localId") is not a draft owned '
        'by account "$accountId"; refusing',
      );
      return false;
    }
    return await deleteUnsynced(localId) == UnsyncedDeleteResult.deleted;
  }
}

List<String> _serverPhotos(List<String> photos) => photos
    .where(
      (photo) =>
          Uri.tryParse(photo)?.hasAuthority == true ||
          photo.startsWith('/api/') ||
          (!photo.contains('/') && !photo.contains('\\')),
    )
    .toList();
