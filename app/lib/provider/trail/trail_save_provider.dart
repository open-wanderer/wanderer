import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/photo_asset.dart';
import 'package:wanderer/models/tag.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';
import 'package:wanderer/provider/trail/tag_provider.dart';
import 'package:wanderer/provider/waypoint/waypoint_provider.dart';
import 'package:wanderer/store/current_account.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/store/local_trail_store.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/gpx/gpx.dart';
import 'package:wanderer/util/local/id.dart';
import 'package:wanderer/util/trail/form_data.dart';
import 'package:wanderer/util/object_diff.dart';

part 'trail_save_provider.g.dart';

class TrailSaveResult {
  final Trail trail;

  /// Whether `trail.expand.waypointsViaTrail` may be INCOMPLETE.
  ///
  /// Read by callers as "this waypoint set is not authoritative" -- it is
  /// wired straight to `applyServerTrailToLibraryRow`'s
  /// `waypointsAreAuthoritative:` (negated) in `trail_create_screen.dart`,
  /// where a false negative makes the store prune a still-live waypoint out
  /// of the offline copy.
  ///
  /// So EVERY path that omits a waypoint from the returned set must set
  /// this, not just the ones that caught an exception. The name
  /// says "failures" for history; the property callers depend on is
  /// completeness.
  final bool hadWaypointFailures;
  final bool hasPendingPhotos;
  final int rejectedPhotoCount;

  /// Editor-only cover selection; it does not change [trail]'s server cover.
  final String? pendingCoverPath;

  /// The completed trail photo job could not be cleaned up locally. The
  /// returned photo and waypoint identities are still confirmed.
  final bool photoCleanupFailed;
  final Set<String> confirmedEditorPhotoIds;

  const TrailSaveResult({
    required this.trail,
    this.hadWaypointFailures = false,
    this.hasPendingPhotos = false,
    this.rejectedPhotoCount = 0,
    this.pendingCoverPath,
    this.photoCleanupFailed = false,
    this.confirmedEditorPhotoIds = const {},
  });
}

@Riverpod(keepAlive: true)
class TrailSave extends _$TrailSave {
  @override
  FutureOr<void> build() {}

  /// Resolves any client-created (unsaved, `id == null`) [tags] into real
  /// PocketBase records, returning the full tag list (existing + newly
  /// created) with real ids.
  ///
  /// Public so the deferred-upload drain (`trail_sync_provider.dart`) can
  /// reuse the exact same tag-reuse-vs-create rule it applies at
  /// interactive save time.
  Future<List<Tag>> resolveTags(
    List<Tag> tags, {
    PhotoWriteSession? session,
  }) async {
    final resolved = <Tag>[];
    for (final tag in tags) {
      session?.check();
      if (tag.id != null && tag.id!.isNotEmpty) {
        resolved.add(tag);
      } else {
        resolved.add(await ref.read(tagProvider.notifier).create(tag.name));
        session?.check();
      }
    }
    return resolved;
  }

  Future<Map<String, dynamic>> _writeMetadata(
    Trail trail,
    PhotoWriteSession session, {
    required bool create,
    bool captureEdit = false,
  }) async {
    final form = trail.toFormData(isCreate: create);
    final route = session.route(
      create ? '/trail/form' : '/trail/form/${trail.id}',
    );
    final request = create
        ? session.api.put(
            route,
            data: form,
            queryParameters: {'expand': 'category,tags,author'},
          )
        : session.api.post(
            route,
            data: form,
            queryParameters: {'expand': 'category,tags,author'},
          );
    final fallback = trail.toJson();
    if (captureEdit) {
      // A committed write may return a partial savedRecord. Do not make
      // optional defaults look like fields explicitly returned by the server.
      for (final key in [
        'moving_duration',
        'lat',
        'lon',
        'min_lat',
        'max_lat',
        'min_lon',
        'max_lon',
        'expand',
      ]) {
        fallback.remove(key);
      }
    }
    return photoMetadataWrite(request, fallback);
  }

  Future<TrailSaveResult> createTrail(
    Trail trail, {
    required String authorId,
    required List<File> newPhotos,
  }) async {
    final api = ref.read(apiProvider);
    final session = PhotoWriteSession(
      api,
      currentEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
    );
    final resolvedTags = await resolveTags(
      trail.expand?.tags ?? const [],
      session: session,
    );

    final trailToSend = trail.copyWith(
      author: authorId,
      tags: resolvedTags.map((t) => t.id!).toList(),
    );

    final body = await _writeMetadata(trailToSend, session, create: true);

    var model = Trail.fromJson(body);
    var pendingPhotos = false;
    var rejected = 0;
    var completedPhotoJob = false;
    if (newPhotos.isNotEmpty) {
      session.check();
      final result = await ref
          .read(photoMutationServiceProvider)
          .apply(
            target: PhotoTarget.trail(model.id),
            actorId: authorId,
            serverBaseUrl: session.baseUrl,
            newPhotos: newPhotos.map((file) => file.path).toList(),
            existingPhotos: model.photos,
          );
      pendingPhotos = result.pending;
      rejected += result.rejectedCount;
      model = _withPhotoResult(model, result);
      completedPhotoJob = !result.pending;
    }

    session.check();
    final waypointNotifier = ref.read(waypointSaveProvider.notifier);
    final createdWaypoints = <Waypoint>[];
    var hadFailures = false;

    for (final waypoint in trail.expand?.waypointsViaTrail ?? const []) {
      session.check();
      try {
        createdWaypoints.add(
          await waypointNotifier.create(
            waypoint,
            authorId: authorId,
            trailId: model.id,
          ),
        );
        rejected += waypointNotifier.rejectedPhotoCount;
      } catch (e) {
        hadFailures = true;
      }
    }

    model = model.copyWith(
      expand: (model.expand ?? const TrailExpand()).copyWith(
        waypointsViaTrail: createdWaypoints,
        tags: resolvedTags,
        // Trail.fromJson never populates expand.gpx/gpxData (gpx is
        // includeFromJson: false; gpxData only comes from the server's file
        // endpoint). Carry the just-submitted track forward so TrailMap
        // (which gates the route line and markers on expand.gpx != null)
        // doesn't go blank the instant the caller adopts this result.
        gpx: trailToSend.expand?.gpx,
        gpxData: trailToSend.expand?.gpxData,
      ),
    );

    pendingPhotos |= (model.expand?.waypointsViaTrail ?? const []).any(
      (waypoint) => waypoint.localPhotos.isNotEmpty,
    );
    if (completedPhotoJob) {
      await ref
          .read(photoMutationServiceProvider)
          .acknowledge(
            PhotoTarget.trail(model.id),
            authorId,
            serverBaseUrl: session.baseUrl,
          );
    }
    return TrailSaveResult(
      trail: model,
      hadWaypointFailures: hadFailures,
      hasPendingPhotos: pendingPhotos,
      rejectedPhotoCount: rejected,
    );
  }

  Future<TrailSaveResult> updateTrail(
    Trail oldTrail,
    Trail newTrail, {
    required String authorId,
    required List<File> newPhotos,
    required List<String> removedPhotoFilenames,
    String? coverPhoto,
    bool setCover = false,
    String? oldPendingCoverPath,
    List<String> removedPendingPaths = const [],
    PhotoWriteSession? writeSession,
    bool captureEdit = false,
    void Function(Trail, CaptureTrackFields)? onCaptureMetadataAccepted,
  }) async {
    final session =
        writeSession ??
        PhotoWriteSession(
          ref.read(apiProvider),
          currentEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
        );
    final resolvedTags = await resolveTags(
      newTrail.expand?.tags ?? const [],
      session: session,
    );

    final draftTrack = newTrail.expand?.gpxData;
    final trailToSend = newTrail.copyWith(
      author: oldTrail.author,
      tags: resolvedTags.map((t) => t.id!).toList(),
      expand: captureEdit && draftTrack != null && draftTrack.trim().isEmpty
          ? newTrail.expand?.copyWith(gpxData: null, gpx: null)
          : newTrail.expand,
    );

    final selectedCover = setCover
        ? coverPhoto
        : newTrail.photos.elementAtOrNull(newTrail.thumbnail);
    // Selecting the current server cover can replace a different queued
    // cover. Removing that queued file already cancels its intent, though.
    final previousCover =
        oldPendingCoverPath != null &&
            !removedPendingPaths.contains(oldPendingCoverPath)
        ? oldPendingCoverPath
        : oldTrail.photos.elementAtOrNull(oldTrail.thumbnail);
    final coverChanged = setCover
        ? selectedCover != previousCover
        : oldTrail.thumbnail != newTrail.thumbnail;
    final body = await _writeMetadata(
      trailToSend,
      session,
      create: false,
      captureEdit: captureEdit,
    );
    session.check();
    if (captureEdit && body['id'] != newTrail.id) {
      throw const FormatException('Unexpected trail ID in save response');
    }

    var model = _withKnownPreviewMetadata(Trail.fromJson(body), oldTrail);
    if (captureEdit) {
      final effective = _effectiveCaptureTrack(model, trailToSend, body);
      model = effective.trail.copyWith(
        expand: effective.trail.expand!.copyWith(tags: resolvedTags),
      );
      // The route POST is already committed independently of the photo
      // journal and child writes below. Reconcile it before any later I/O
      // can fail and leave the next editor sending last week's track.
      session.check();
      onCaptureMetadataAccepted?.call(model, effective.fields);
    }
    var pendingPhotos = false;
    String? pendingCoverPath;
    var rejected = 0;
    var completedPhotoJob = false;
    var confirmedEditorPhotoIds = const <String>{};
    if (newPhotos.isNotEmpty ||
        oldTrail.localPhotos.isNotEmpty ||
        removedPhotoFilenames.isNotEmpty ||
        coverChanged ||
        removedPendingPaths.isNotEmpty) {
      session.check();
      final result = await ref
          .read(photoMutationServiceProvider)
          .apply(
            target: PhotoTarget.trail(model.id),
            actorId: authorId,
            serverBaseUrl: session.baseUrl,
            removedPendingPaths: removedPendingPaths,
            newPhotos: newPhotos.map((file) => file.path).toList(),
            removedPhotos: removedPhotoFilenames,
            existingPhotos: model.photos,
            setCover: coverChanged,
            coverPhoto: selectedCover,
          );
      pendingPhotos = result.pending;
      pendingCoverPath = result.pendingCoverPath;
      rejected += result.rejectedCount;
      model = _withPhotoResult(model, result);
      completedPhotoJob = !result.pending;
      if (captureEdit) {
        confirmedEditorPhotoIds = result.editorUploadReceipts.values
            .map(photoAssetId)
            .nonNulls
            .toSet();
      }
    }

    final diff = compareObjectArrays<Waypoint>(
      oldTrail.expand?.waypointsViaTrail ?? const [],
      newTrail.expand?.waypointsViaTrail ?? const [],
      idOf: (w) => w.listKey,
    );

    session.check();
    final waypointNotifier = ref.read(waypointSaveProvider.notifier);
    var hadFailures = false;

    final finalWaypoints = <Waypoint>[
      for (final wp in newTrail.expand?.waypointsViaTrail ?? const [])
        if (!diff.added.contains(wp) && !diff.updated.contains(wp)) wp,
    ];

    for (final wp in diff.added) {
      session.check();
      try {
        final created = await waypointNotifier.create(
          wp,
          authorId: authorId,
          trailId: newTrail.id,
          writeSession: session,
        );
        finalWaypoints.add(
          captureEdit ? created.copyWith(localKey: wp.localKey) : created,
        );
        rejected += waypointNotifier.rejectedPhotoCount;
      } catch (_) {
        hadFailures = true;
      }
    }

    for (final wp in diff.updated) {
      session.check();
      final old = (oldTrail.expand?.waypointsViaTrail ?? const [])
          .where((o) => o.id == wp.id)
          .firstOrNull;
      if (old == null) {
        // Dropping `wp` here without marking makes
        // `finalWaypoints` incomplete while `hadWaypointFailures` stays
        // false, and the caller passes `waypointsAreAuthoritative:
        // !hadWaypointFailures` -- so `applyServerTrailToLibraryRow` prunes
        // a still-live waypoint out of the offline copy. That is exactly
        // the failure `waypointsAreAuthoritative` was added to close.
        // Reachable because `diff` is keyed on `listKey` (`id` when
        // non-empty, else `localKey`) while this re-lookup is on `id`: an
        // old waypoint with id `X` and no localKey against a new one with
        // `localKey == 'X'` and an empty id matches on listKey and misses
        // here. `hadWaypointFailures` means "this waypoint set is not
        // authoritative", not "an exception was thrown".
        hadFailures = true;
        continue;
      }
      try {
        final updated = await waypointNotifier.updateWaypoint(
          old,
          wp,
          authorId: authorId,
          writeSession: session,
        );
        finalWaypoints.add(
          captureEdit ? updated.copyWith(localKey: wp.localKey) : updated,
        );
        rejected += waypointNotifier.rejectedPhotoCount;
      } catch (_) {
        hadFailures = true;
      }
    }

    for (final wp in diff.deleted) {
      session.check();
      final store = ref.read(objectBoxProvider);
      final accountId = currentAccountId(store);
      try {
        await waypointNotifier.delete(wp, writeSession: session);
        session.check();
        if (accountId != null && currentAccountId(store) == accountId) {
          final removed = removeQueuedWaypoint(
            store,
            accountId: accountId,
            trailId: newTrail.id,
            waypointId: wp.id,
          );
          for (final sources in removed) {
            await deleteUnsyncedPhotoFiles(
              accountId,
              sources.localId,
              sources.paths,
            );
          }
        }
      } catch (_) {
        hadFailures = true;
      }
    }

    model = model.copyWith(
      expand: (model.expand ?? const TrailExpand()).copyWith(
        waypointsViaTrail: finalWaypoints,
        tags: resolvedTags,
        gpx: captureEdit ? model.expand?.gpx : trailToSend.expand?.gpx,
        gpxData: captureEdit
            ? model.expand?.gpxData
            : trailToSend.expand?.gpxData,
      ),
    );

    pendingPhotos |= (model.expand?.waypointsViaTrail ?? const []).any(
      (waypoint) => waypoint.localPhotos.isNotEmpty,
    );
    var photoCleanupFailed = false;
    if (completedPhotoJob) {
      session.check();
      try {
        await ref
            .read(photoMutationServiceProvider)
            .acknowledge(
              PhotoTarget.trail(model.id),
              authorId,
              serverBaseUrl: session.baseUrl,
            );
      } on FileSystemException catch (error, stack) {
        if (!captureEdit) rethrow;
        session.check();
        // This acknowledgement is local cleanup, not part of committing the
        // already confirmed route photos or children. Retain their IDs in
        // the editor to avoid a second child create on the next Save.
        photoCleanupFailed = true;
        debugPrint('Capture edit photo acknowledgement failed: $error\n$stack');
      }
      if (captureEdit) session.check();
    }
    return TrailSaveResult(
      trail: model,
      hadWaypointFailures: hadFailures,
      hasPendingPhotos: pendingPhotos,
      rejectedPhotoCount: rejected,
      pendingCoverPath: pendingCoverPath,
      photoCleanupFailed: photoCleanupFailed,
      confirmedEditorPhotoIds: confirmedEditorPhotoIds,
    );
  }

  ({Trail trail, CaptureTrackFields fields}) _effectiveCaptureTrack(
    Trail returned,
    Trail submitted,
    Map<String, dynamic> response,
  ) {
    bool nonempty(String? text) => text != null && text.trim().isNotEmpty;
    final submittedXml = submitted.expand?.gpxData;
    final returnedXml = returned.expand?.gpxData;
    final xml = nonempty(returnedXml) ? returnedXml : submittedXml;
    final gpx = xml == submittedXml && submitted.expand?.gpx != null
        ? submitted.expand?.gpx
        : xml == null
        ? null
        : parseGpxSafely(xml);
    final bounds = gpx?.getBounds();
    double? scalar(String key) {
      final value = response[key];
      return value is num && value.isFinite ? value.toDouble() : null;
    }

    final maxLat = scalar('max_lat') ?? bounds?.latitudeNorth;
    final minLat = scalar('min_lat') ?? bounds?.latitudeSouth;
    final maxLon = scalar('max_lon') ?? bounds?.longitudeEast;
    final minLon = scalar('min_lon') ?? bounds?.longitudeWest;
    return (
      trail: returned.copyWith(
        name: response.containsKey('name') ? returned.name : submitted.name,
        location: response.containsKey('location')
            ? returned.location
            : submitted.location,
        date: response.containsKey('date') ? returned.date : submitted.date,
        public: response.containsKey('public')
            ? returned.public
            : submitted.public,
        completed: response.containsKey('completed')
            ? returned.completed
            : submitted.completed,
        difficulty: response.containsKey('difficulty')
            ? returned.difficulty
            : submitted.difficulty,
        description: response.containsKey('description')
            ? returned.description
            : submitted.description,
        category: response.containsKey('category')
            ? returned.category
            : submitted.category,
        subcategory: response.containsKey('subcategory')
            ? returned.subcategory
            : submitted.subcategory,
        distance: scalar('distance') ?? submitted.distance,
        elevationGain: scalar('elevation_gain') ?? submitted.elevationGain,
        elevationLoss: scalar('elevation_loss') ?? submitted.elevationLoss,
        duration: scalar('duration') ?? submitted.duration,
        movingDuration: response.containsKey('moving_duration')
            ? returned.movingDuration
            : submitted.movingDuration,
        lat: response.containsKey('lat') ? returned.lat : submitted.lat,
        lon: response.containsKey('lon') ? returned.lon : submitted.lon,
        maxLat: maxLat ?? submitted.maxLat,
        minLat: minLat ?? submitted.minLat,
        maxLon: maxLon ?? submitted.maxLon,
        minLon: minLon ?? submitted.minLon,
        expand: (returned.expand ?? const TrailExpand()).copyWith(
          gpx: gpx,
          gpxData: xml,
        ),
      ),
      fields: (
        movingDuration:
            response.containsKey('moving_duration') ||
            submitted.movingDuration != null,
        lat: response.containsKey('lat') || submitted.lat != null,
        lon: response.containsKey('lon') || submitted.lon != null,
        bounds:
            maxLat != null &&
            minLat != null &&
            maxLon != null &&
            minLon != null,
      ),
    );
  }

  Trail _withKnownPreviewMetadata(Trail model, Trail previous) {
    if (model.id != previous.id) return model;
    final knownPreviews = {
      for (final link in previous.expand?.photoAssets ?? <PhotoAssetLink>[])
        if (link.photoAsset?.id == link.asset &&
            link.photoAsset!.isGeneratedRoutePreview)
          link.asset: link.photoAsset!,
    };
    if (knownPreviews.isEmpty) return model;

    // The asset server adds the expand to metadata saves, but it can be
    // missing/incomplete. Retain preview evidence only for IDs still present
    // in the response, without inventing a link's thumbnail mark.
    final links = {
      for (final link in model.expand?.photoAssets ?? <PhotoAssetLink>[])
        link.asset: link,
    };
    var changed = false;
    for (final id in model.photos.map(photoAssetId).whereType<String>()) {
      final known = knownPreviews[id];
      final link = links[id];
      if (known == null || link?.photoAsset != null) continue;
      links[id] = PhotoAssetLink(
        asset: id,
        isThumbnail: link?.isThumbnail ?? false,
        photoAsset: known,
      );
      changed = true;
    }
    return changed
        ? model.copyWith(
            expand: (model.expand ?? const TrailExpand()).copyWith(
              photoAssets: links.values.toList(),
            ),
          )
        : model;
  }

  Trail _withPhotoResult(Trail model, PhotoMutationResult result) {
    final previews = (model.expand?.photoAssets ?? const [])
        .where((link) => link.photoAsset?.isGeneratedRoutePreview == true)
        .map((link) => link.asset)
        .toSet();
    final realPhotos = result.photos
        .where((photo) => !previews.contains(photoAssetId(photo)))
        .toList();
    final requested =
        result.coverPhoto ?? model.photos.elementAtOrNull(model.thumbnail);
    final chosen =
        requested != null &&
            result.photos.contains(requested) &&
            (realPhotos.isEmpty || !previews.contains(photoAssetId(requested)))
        ? requested
        : realPhotos.firstOrNull ?? result.photos.firstOrNull;
    final index = chosen == null ? 0 : result.photos.indexOf(chosen);
    return model.copyWith(
      photos: result.photos,
      localPhotos: result.pendingPaths,
      thumbnail: index < 0 ? 0 : index,
    );
  }

  Future<void> deleteTrail(Trail trail) async {
    final api = ref.read(apiProvider);
    final session = PhotoWriteSession(
      api,
      currentEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
    );
    final actor = ref.read(authProvider).value?.actorId ?? trail.author;
    final route = session.route('/trail/${recordIdDirSegment(trail.id)}');
    final children = <String>{
      ...?trail.expand?.waypointsViaTrail?.map((waypoint) => waypoint.id),
    };
    final response = await api.get(
      route,
      queryParameters: {'expand': 'waypoints_via_trail'},
    );
    final expanded = (response.data as Map)['expand'];
    if (expanded is Map && expanded['waypoints_via_trail'] is List) {
      children.addAll(
        (expanded['waypoints_via_trail'] as List)
            .whereType<Map>()
            .map((waypoint) => waypoint['id'])
            .whereType<String>(),
      );
    }
    session.check();
    await api.delete(route);
    for (final id in children.where((id) => id.isNotEmpty)) {
      await ref
          .read(photoMutationServiceProvider)
          .drop(
            PhotoTarget.waypoint(id),
            actor,
            serverBaseUrl: session.baseUrl,
          );
    }
    await ref
        .read(photoMutationServiceProvider)
        .drop(
          PhotoTarget.trail(trail.id),
          actor,
          serverBaseUrl: session.baseUrl,
        );
  }
}
