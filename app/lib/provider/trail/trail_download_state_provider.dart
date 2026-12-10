import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/components/trail/missing_coverage_sheet.dart';
import 'package:wanderer/entities/region_entity.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/download_notification_provider.dart';
import 'package:wanderer/provider/glyph_sprite_cache_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/region/region_provider.dart';
import 'package:wanderer/provider/region/tile_repository_provider.dart';
import 'package:wanderer/provider/router_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_download_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/services/download_notification_service.dart';
import 'package:wanderer/services/trail_download_service.dart';
import 'package:wanderer/store/current_account.dart';
import 'package:wanderer/util/region/coverage.dart';

part 'trail_download_state_provider.g.dart';

/// Trail ids currently being downloaded, shared across every download entry
/// point (detail screen button, dropdown menu item) so starting a download
/// from one immediately disables the others instead of allowing a duplicate,
/// racing download of the same trail. `keepAlive` so the in-progress state
/// survives whichever widget happens to rebuild or unmount mid-download.
@Riverpod(keepAlive: true)
class DownloadingTrailIds extends _$DownloadingTrailIds {
  final _notifications = _TrailNotificationQueue();

  @override
  Set<String> build() => {};

  /// Unlike Download, Update needs only an id, not a display model. It
  /// updates the trail snapshot, independently of optional map packages.
  Future<void> update(Trail trail) async {
    if (state.contains(trail.id)) return;
    final notification = ref.read(downloadNotificationServiceProvider);
    final session = _session();
    final notice = _notifications.claim(
      notification,
      session.token,
      session.isCurrent,
    );
    state = {...state, trail.id};
    try {
      var lastPercent = -2;
      void progress(int done, int total) {
        final percent = total == 0 ? -1 : (done * 100 ~/ total);
        if (percent <= lastPercent) return;
        lastPercent = percent;
        unawaited(
          notice.show(() => notification.showProgress(trail.name, done, total)),
        );
      }

      progress(0, 0);
      final result = await ref
          .read(trailDownloadServiceProvider)
          .refreshTrail(
            trail.id,
            savedByUserId: session.account,
            cancelToken: session.token,
            isSessionCurrent: session.isCurrent,
            subcategories: ref.read(subcategoryProvider),
            onProgress: progress,
          );
      if (!session.isCurrent()) return;
      ref.invalidate(trailLibraryProvider);
      _toastResult(result, isUpdate: true);
      await notice.finish(
        () => notification.showTrailOutcome(
          trail.name,
          result.isPartial ? _partialMessage(result) : 'Offline trail updated',
        ),
      );
    } catch (error) {
      if (!session.isCurrent()) return;
      final message = _errorMessage(error, isUpdate: true);
      _toastError(message);
      await notice.finish(
        () => notification.showTrailOutcome(trail.name, message),
      );
    } finally {
      if (ref.mounted) state = {...state}..remove(trail.id);
      if (!session.isCurrent()) await notice.dismiss();
    }
  }

  Future<void> download(Trail trail) async {
    if (state.contains(trail.id)) return;
    if (trail.isLocal) {
      _toastError(_errorMessage(TrailDownloadFailure.needsServerTrail));
      return;
    }
    final session = _session();
    state = {...state, trail.id};

    // Hoisted above the outer try/finally below so the post-try
    // region-futures wait, aggregate-subscription close, and glyph-cache
    // await (all of which must run AFTER the trail download settles, exactly
    // as before) can still reference them. Populated inside the try; the
    // only ways to reach the code below the try are (a) normal completion,
    // where all three are assigned, since (b) the dismiss-abort `return` and
    // any exception both exit via the outer `finally` first.
    final regionFutures = <Future<void>>[];
    ProviderSubscription? aggregateSub;
    Future<void>? glyphCacheWarm;
    _TrailNotification? notice;
    // Set once the trail's own download resolves so
    // the deferred aggregate success below (fired after all region futures
    // settle) knows whether the trail side actually succeeded.
    TrailDownloadResult? trailResult;

    try {
      // Coverage guard: a local-only, synchronous check
      // against the region catalog snapshot, run BEFORE any download starts.
      // Read the already-persisted local snapshot only -- never trigger
      // a network catalog fetch on the download tap.
      final regions = ref.read(regionListNotifierProvider);
      // Usable coverage = overlapping regions that either already cover offline
      // or are downloadable from the server right now. A region that overlaps
      // but is still building/errored or was removed from the server is NOT
      // usable coverage, so a trail covered only by such regions correctly
      // warns "not covered by any offered region" instead of silently
      // downloading with no offline map — and never gets offered a Download
      // action that can only fail.
      final usable = usableCoverageRegions(trail, regions);
      final missing = missingCoverageRegions(trail, regions);

      MissingCoverageSelection? selection;

      if (usable.isEmpty) {
        // The trail's bbox falls inside no usable catalog region at all
        // -- a genuine no-region gap. Non-blocking warning; the download still
        // proceeds below, unchanged, no sheet.
        ref
            .read(toastProvider.notifier)
            .add(
              ToastMessage(
                type: ToastType.info,
                icon: FontAwesomeIcons.triangleExclamation,
                text: "Part of this trail isn't covered by any offered region.",
              ),
            );
      } else if (missing.isNotEmpty) {
        // One or more overlapping regions aren't downloaded/updateAvailable --
        // surface the missing-coverage sheet.
        final ctx = navigatorKey.currentContext;
        if (ctx != null) {
          selection = await showMissingCoverageSheet(ctx, trail, missing);
          if (selection == null) {
            // Dismissed (swipe/tap-outside) -- abort the whole download.
            // Nothing starts at all, matching the architecture
            // diagram's "dismiss -> download() ABORTS". The outer `finally`
            // below clears trail.id from state.
            return;
          }
        }
        // ctx == null: never strand the user -- fall through to a trail-only
        // download exactly as the fully-covered path below.
      }
      // else: overlapping.isNotEmpty && missing.isEmpty -- fully covered:
      // fall straight through to the existing download body below,
      // no sheet, no extra toast, byte-for-byte unchanged from today.

      if (!session.isCurrent()) return;
      final trailDownloadService = ref.read(trailDownloadServiceProvider);
      final notificationService = ref.read(downloadNotificationServiceProvider);
      final trailNotice = notice = _notifications.claim(
        notificationService,
        session.token,
        session.isCurrent,
      );

      // Trail download is a second, independent trigger for the shared
      // app-wide glyph/sprite cache warm. Fire it concurrently with the trail
      // download and await it separately (below) so a glyph-cache failure never
      // fails or corrupts the trail entity write. Idempotent + keepAlive → a
      // no-op if the map was already opened first.
      glyphCacheWarm = ref.read(glyphSpriteCacheProvider.future);

      ref
          .read(toastProvider.notifier)
          .add(
            ToastMessage(
              type: ToastType.info,
              icon: FontAwesomeIcons.download,
              text: 'Downloading ${trail.name}...',
            ),
          );

      // Start every checked region package alongside the trail, all
      // fire-and-forget -- never awaited before the trail download starts.
      // downloadVector/downloadDem are already idempotent/re-entry-guarded, so
      // no second guard is added here.
      final vectorRegions = selection?.vectorRegions ?? const <RegionEntity>[];
      final demRegions = selection?.demRegions ?? const <RegionEntity>[];
      final hasSelectedPackages =
          vectorRegions.isNotEmpty || demRegions.isNotEmpty;
      final tileRepoNotifier = ref.read(tileRepositoryStatusProvider.notifier);

      // Unified id-42 notification aggregating the trail's onProgress
      // callback with every selected package's live progress -- only when at
      // least one package was selected. The 0-region path below keeps calling
      // showProgress(trail.name, ...) completely unchanged.
      var lastTrailFraction = 0.0;
      final itemCount = 1 + vectorRegions.length + demRegions.length;

      // Per-package monotonic completion latches.
      // tileRepositoryStatusProvider's vectorProgress/demProgress fields are
      // an EPHEMERAL "currently downloading" signal that
      // tile_repository_provider.dart deliberately clears back to null the
      // instant a package finishes (its documented per-region Settings/
      // Regions "downloading" signal -- untouched, NOT modified here). A raw
      // `?? 0.0` read of that field cannot distinguish "not started" from
      // "just finished" -- both read null -- so a finished package's
      // contribution would snap from 1.0 back to 0.0 the moment it
      // completes. These latch maps fix that: live progress only ever RAISES
      // a package's latched contribution (see updateAggregate below), and
      // each package's own future forces its latch to a full 1.0 on
      // completion (see the whenComplete callbacks below), so the
      // contribution can never move backwards once set. Two separate maps
      // (never one keyed solely by region.path) so a region checked for BOTH
      // Vector and DEM doesn't collide on a single key. Keyed by `path`, which
      // is also how `tileRepositoryStatusProvider` keys its state.
      final vectorLatched = {
        for (final region in vectorRegions) region.path: 0.0,
      };
      final demLatched = {for (final region in demRegions) region.path: 0.0};

      void updateAggregate() {
        if (!trailNotice.canWrite) return;
        final packageStates = ref.read(tileRepositoryStatusProvider);
        var sum = lastTrailFraction;
        for (final region in vectorRegions) {
          final live = packageStates[region.path]?.vectorProgress;
          if (live != null && live > vectorLatched[region.path]!) {
            vectorLatched[region.path] = live;
          }
          sum += vectorLatched[region.path]!;
        }
        for (final region in demRegions) {
          final live = packageStates[region.path]?.demProgress;
          if (live != null && live > demLatched[region.path]!) {
            demLatched[region.path] = live;
          }
          sum += demLatched[region.path]!;
        }
        final combined = (sum / itemCount).clamp(0.0, 1.0);
        unawaited(
          trailNotice.show(
            () => notificationService.showAggregateProgress(
              'Downloading offline content',
              'Downloading… ${(combined * 100).round()}% · $itemCount items',
              (combined * 100).round(),
              100,
            ),
          ),
        );
      }

      // `showNotification: false` on both: the aggregate id-42 notification
      // built above already spans the trail plus every selected package, so
      // letting each package raise its own would double-report one transfer.
      // The Settings/Regions screen, which has no aggregate, keeps the default.
      regionFutures.addAll([
        for (final region in vectorRegions)
          tileRepoNotifier
              .downloadVector(region.path, showNotification: false)
              .whenComplete(() {
                vectorLatched[region.path] = 1.0;
                updateAggregate();
              }),
        for (final region in demRegions)
          tileRepoNotifier
              .downloadDem(region.path, showNotification: false)
              .whenComplete(() {
                demLatched[region.path] = 1.0;
                updateAggregate();
              }),
      ]);

      // `Ref.listenManual` (WidgetRef-only) isn't available on a Notifier's
      // plain `Ref`; `ref.container.listen` is the equivalent manually-closed
      // subscription API for provider/notifier code (same underlying
      // ProviderContainer.listen that WidgetRef.listenManual wraps).
      aggregateSub = hasSelectedPackages
          ? ref.container.listen(
              tileRepositoryStatusProvider,
              (_, _) => updateAggregate(),
            )
          : null;

      if (hasSelectedPackages) {
        updateAggregate();
      } else {
        await trailNotice.show(
          () => notificationService.showProgress(trail.name, 0, 0),
        );
      }

      try {
        trailResult = await trailDownloadService.downloadTrail(
          trail,
          subcategories: ref.read(subcategoryProvider),
          // Claims this trail for the downloading account -- what scopes the
          // offline library without deleting anything on logout.
          savedByUserId: session.account,
          cancelToken: session.token,
          isSessionCurrent: session.isCurrent,
          onProgress: (done, total) {
            if (hasSelectedPackages) {
              lastTrailFraction = total > 0 ? (done / total).clamp(0, 1) : 0;
              updateAggregate();
            } else {
              unawaited(
                trailNotice.show(
                  () =>
                      notificationService.showProgress(trail.name, done, total),
                ),
              );
            }
          },
        );
        // The trail's own contribution is driven to a
        // full 1.0 the instant downloadTrail() resolves -- guarantees its
        // term reaches full in the aggregate even if the final onProgress
        // tick never fired (e.g. the download ended in the generating
        // phase) -- and trailResult records that the trail side is done,
        // consumed by the deferred aggregate-success call after the region
        // futures below settle.
        lastTrailFraction = 1.0;
        // Only fire the immediate id-42 success on
        // the trail-only path (no packages selected). When packages ARE
        // selected, the id-42 notification must keep advancing until they
        // settle too -- see the deferred success call below, after
        // aggregateSub?.close().
        if (session.isCurrent()) {
          if (regionFutures.isEmpty) {
            await trailNotice.finish(
              () => _showDownloadResult(
                notificationService,
                trail.name,
                trailResult!,
              ),
            );
          }
          if (session.isCurrent()) {
            ref.invalidate(trailLibraryProvider);
            _toastResult(trailResult);
          }
        }
      } catch (error) {
        if (session.isCurrent()) {
          final message = _errorMessage(error);
          _toastError(message);
          await trailNotice.finish(
            () => notificationService.showTrailOutcome(trail.name, message),
          );
        }
      }
    } finally {
      // The single, sole cleanup of trail.id -- always runs, whether
      // the method above completed normally, dismissed via the missing-
      // coverage sheet, or threw anywhere in between. The download button is
      // never permanently stranded/disabled. Unlock timing is unchanged: this
      // still fires the instant the trail download settles, NOT delayed until
      // the region packages below finish.
      if (ref.mounted) state = {...state}..remove(trail.id);
      if (!session.isCurrent()) await notice?.dismiss();
    }

    // Best-effort: a region package failure must never fail or error the
    // trail download's own success/error path -- it surfaces through the
    // region engine's own Settings/Regions status instead.
    if (regionFutures.isNotEmpty) {
      try {
        await Future.wait(regionFutures);
      } catch (_) {
        // Isolated from the trail download above; nothing to do here.
      } finally {
        // Once the guard's own region packages settle (success
        // or failure), invalidate regionListNotifierProvider so a still-alive
        // RegionListNotifier (e.g. Settings/Offline Regions mounted) re-reads
        // the now-current status from ObjectBox instead of a stale cached
        // ToOne.target -- mirrors settings_offline_regions_screen.dart's
        // _save/_onCancelVector pattern. Only fires when a region mutation
        // actually happened (inside the isNotEmpty guard).
        if (ref.mounted) ref.invalidate(regionListNotifierProvider);
      }
    }
    aggregateSub?.close();

    // The deferred id-42 success. By the time
    // Future.wait(regionFutures) above has returned, every selected
    // package's whenComplete has already latched its contribution to 1.0
    // above, so the final updateAggregate() call shows 100% -- only THEN
    // does this call replace it with the success state, instead of firing
    // the instant the trail alone resolved. Only fires when packages were
    // selected AND the trail side actually completed (trailResult) --
    // matches the trail-only-path guard above, so a failed trail download
    // never gets a false success notification here.
    if (regionFutures.isNotEmpty &&
        trailResult != null &&
        session.isCurrent()) {
      final result = trailResult;
      final notification = ref.read(downloadNotificationServiceProvider);
      await notice.finish(
        () => _showDownloadResult(notification, trail.name, result),
      );
    } else if (!session.isCurrent()) {
      await notice.dismiss();
    }

    // Await the shared cache warm separately: its failure is isolated from
    // the trail download's success/failure above so a glyph/sprite miss
    // never surfaces as a trail-download error.
    try {
      await glyphCacheWarm;
    } catch (_) {
      // Best-effort: glyph/sprite cache warm failure must not block or fail
      // the offline trail download.
    }
  }

  ({String? account, CancelToken token, bool Function() isCurrent}) _session() {
    final store = ref.read(objectBoxProvider);
    final account = currentAccountId(store);
    final api = ref.read(apiProvider);
    final apiNotifier = ref.read(apiProvider.notifier);
    final epoch = apiNotifier.sessionEpoch;
    final token = apiNotifier.sessionCancelToken;
    return (
      account: account,
      token: token,
      isCurrent: () =>
          ref.mounted &&
          !token.isCancelled &&
          identical(ref.read(apiProvider), api) &&
          apiNotifier.sessionEpoch == epoch &&
          currentAccountId(store) == account,
    );
  }

  void _toastResult(TrailDownloadResult result, {bool isUpdate = false}) {
    ref
        .read(toastProvider.notifier)
        .add(
          ToastMessage(
            type: result.isPartial ? ToastType.warning : ToastType.success,
            icon: result.isPartial
                ? FontAwesomeIcons.triangleExclamation
                : FontAwesomeIcons.circleCheck,
            text: result.isPartial
                ? _partialMessage(result)
                : isUpdate
                ? 'Offline trail updated'
                : 'Trail saved for offline use',
          ),
        );
  }

  void _toastError(String message) {
    ref
        .read(toastProvider.notifier)
        .add(
          ToastMessage(
            type: ToastType.error,
            icon: FontAwesomeIcons.xmark,
            text: message,
          ),
        );
  }
}

/// The platform has one trail notice (id 42). Serialize its async writes
/// and guard them at execution time, not just when a progress tick arrived.
/// Region transfers themselves retain their independent lifetimes.
class _TrailNotificationQueue {
  _TrailNotification? owner;
  CancelToken? _watchedToken;
  Future<void> _tail = Future.value();

  _TrailNotification claim(
    DownloadNotificationService native,
    CancelToken token,
    bool Function() isCurrent,
  ) {
    final lease = owner = _TrailNotification(this, native, isCurrent);
    if (!identical(token, _watchedToken)) {
      _watchedToken = token;
      unawaited(
        token.whenCancel.then((_) async {
          if (identical(token, _watchedToken)) await owner?.dismiss();
        }),
      );
    }
    return lease;
  }

  Future<void> run(Future<void> Function() write) =>
      _tail = _tail.then((_) => write()).catchError((_) {});
}

class _TrailNotification {
  _TrailNotification(this.queue, this.native, this.isCurrent);

  final _TrailNotificationQueue queue;
  final DownloadNotificationService native;
  final bool Function() isCurrent;
  bool _finished = false;

  bool get _owns => identical(queue.owner, this);
  bool get canWrite => _owns && isCurrent();

  Future<void> show(Future<void> Function() write) => queue.run(() async {
    if (canWrite) await write();
  });

  Future<void> finish(Future<void> Function() write) => queue.run(() async {
    if (_finished) return;
    _finished = true;
    if (!isCurrent() || (queue.owner != null && !_owns)) return;
    // A still-current operation may report its outcome once the newer
    // owner has finished, but a displaced lease never resumes progress.
    queue.owner = this;
    try {
      await write();
    } finally {
      if (_owns) {
        queue.owner = null;
        if (!isCurrent()) await native.dismiss();
      }
    }
  });

  Future<void> dismiss() => queue.run(() async {
    if (!_owns) return;
    queue.owner = null;
    await native.dismiss();
  });
}

Future<void> _showDownloadResult(
  DownloadNotificationService notification,
  String name,
  TrailDownloadResult result,
) =>
    (result.isPartial
            ? notification.showTrailOutcome(name, _partialMessage(result))
            : notification.showSuccess(name))
        .catchError((_) {});

String _partialMessage(TrailDownloadResult result) => [
  if (result.photosKept > 0)
    'Could not refresh ${result.photosKept} photo(s); kept the saved copies.',
  if (result.photosUnavailable > 0)
    '${result.photosUnavailable} photo(s) could not be downloaded and have no saved copy.',
  if (result.hasQueuedPicks)
    'Some photo picks are still part of this unsynced trail.'
  else if (result.photosDeferred > 0)
    '${result.photosDeferred} photo(s) were not saved offline.',
  if (result.navigation == OfflineNavigationWarning.kept)
    'Kept the saved directions.',
  if (result.navigation == OfflineNavigationWarning.unavailable)
    'Offline directions are unavailable.',
  if (result.hasQueuedPicks || result.photosDeferred > 0)
    'Update the offline copy after syncing the trail.'
  else
    'Try updating again when connected.',
].join(' ');

String _errorMessage(Object error, {bool isUpdate = false}) => switch (error) {
  TrailDownloadFailure.inventoryUnavailable =>
    'Could not verify the trail and waypoint photo lists. The offline copy is unchanged. '
        'Reconnect and try again; if it keeps happening, check that your server is up to date.',
  TrailDownloadFailure.photoCopiesUncertain => 'Some photos could not be matched to older saved copies. Your offline copy is unchanged. Check that the source photos are available before trying again.',
  TrailDownloadFailure.firstClaimPhotosUnavailable => 'Could not download all photos for this account. The existing offline copy is unchanged. Check your access and try again.',
  TrailDownloadFailure.needsServerTrail =>
    'Connect to the server and open the online trail before downloading it.',
  TrailDownloadFailure.routeUnavailable => 'Could not update the route and directions together. Your offline copy is unchanged. Try again later.',
  TrailDownloadFailure.pendingChanges => 'This trail has unsynced changes. Finish syncing before updating the offline copy.',
  TrailDownloadFailure.changed =>
    'The offline trail or session changed. Reopen the trail and try again.',
  TrailDownloadFailure.storage =>
    'Could not write offline photos. Free up storage and try again.',
  _ =>
    isUpdate
        ? 'Could not update the offline trail. Try again later.'
        : 'Error saving trail',
};
