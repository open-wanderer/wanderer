import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/photo_api_provider.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';

part 'waypoint_provider.g.dart';

/// Thrown by [WaypointSave.create] when `PUT /waypoint` SUCCEEDED but the
/// follow-up photo upload did not.
///
/// It exists to carry [created] -- the record the server already holds -- out
/// to the caller. Without it, a photo-upload failure (the largest and most
/// timeout-prone request in the create sequence) was indistinguishable from a
/// failure to create the record at all, so the upload drain retried the whole
/// step and `PUT /waypoint` ran a second time. There is no server-side
/// idempotency key, so that produced a duplicate
/// waypoint on the server -- up to `kMaxSyncAttempts` of them.
///
/// A caller that can persist an id should persist `created.id` before
/// rethrowing; a caller that only counts failures can treat this like any
/// other throw.
class WaypointPhotoUploadException implements Exception {
  /// The waypoint record the server created, with its server-assigned id.
  final Waypoint created;

  /// The underlying photo-upload failure.
  final Object cause;

  const WaypointPhotoUploadException(this.created, this.cause);

  @override
  String toString() =>
      'WaypointPhotoUploadException(waypoint "${created.id}" was created but '
      'its photos failed to upload: $cause)';
}

@Riverpod(keepAlive: true)
class WaypointSave extends _$WaypointSave {
  int rejectedPhotoCount = 0;
  @override
  FutureOr<void> build() {}

  Future<Waypoint> create(
    Waypoint waypoint, {
    required String authorId,
    required String trailId,
    PhotoApiMode mode = PhotoApiMode.assets,
    bool retainPhotoReceipts = false,
  }) async {
    final api = ref.read(apiProvider);
    final session = PhotoWriteSession(
      api,
      currentEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
    );
    rejectedPhotoCount = 0;
    final body = waypoint.toJson()
      ..remove('id')
      ..remove('collectionId')
      ..remove('collectionName')
      ..remove('created')
      ..remove('updated')
      ..remove('expand')
      ..['author'] = authorId
      ..['trail'] = trailId;

    if (mode != PhotoApiMode.legacy) body.remove('photos');
    final response = await photoMetadataWrite(
      api.put(session.route('/waypoint'), data: body),
      waypoint.toJson(),
    );
    final created = Waypoint.fromJson(response);

    if (waypoint.localPhotos.isEmpty) return created;

    // Past this line the record EXISTS server-side. Any failure below must
    // therefore surface the created record rather than looking like "the
    // waypoint was never created" -- see [WaypointPhotoUploadException].
    try {
      // Only the unpublished legacy capture queue can opt into multipart.
      if (mode == PhotoApiMode.legacy) {
        try {
          return await _uploadLegacyPhotos(
            created,
            waypoint.localPhotos,
            session,
          );
        } on DioException catch (error) {
          if (!isLegacyPhotoFieldRemoved(error)) rethrow;
          // The server rejected the old field before writing photos. Keep the
          // original picks and hand them to the Asset journal for this ID.
        }
      }
      return await _uploadPhotos(
        created,
        authorId: authorId,
        retainPhotoReceipts: retainPhotoReceipts,
        session: session,
        newPhotos: waypoint.localPhotos,
        removedFilenames: const [],
      );
    } catch (e) {
      throw WaypointPhotoUploadException(created, e);
    }
  }

  Future<Waypoint> updateWaypoint(
    Waypoint oldWaypoint,
    Waypoint newWaypoint, {
    required String authorId,
  }) async {
    final api = ref.read(apiProvider);
    final session = PhotoWriteSession(
      api,
      currentEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
    );
    rejectedPhotoCount = 0;
    final body = newWaypoint.toJson()
      ..remove('id')
      ..remove('collectionId')
      ..remove('collectionName')
      ..remove('created')
      ..remove('updated')
      ..remove('expand')
      ..remove('author')
      ..remove('trail')
      ..remove('photos');

    final response = await photoMetadataWrite(
      api.post(session.route('/waypoint/${newWaypoint.id}'), data: body),
      newWaypoint.toJson(),
    );
    var updated = Waypoint.fromJson(response);

    final removedFilenames = oldWaypoint.photos
        .where((p) => !newWaypoint.photos.contains(p))
        .toList();

    if (newWaypoint.localPhotos.isNotEmpty ||
        removedFilenames.isNotEmpty ||
        newWaypoint.removedPendingPhotos.isNotEmpty ||
        (await ref
                .read(photoMutationServiceProvider)
                .pendingPaths(
                  PhotoTarget.waypoint(newWaypoint.id),
                  authorId,
                  serverBaseUrl: session.baseUrl,
                ))
            .isNotEmpty) {
      updated = await _uploadPhotos(
        updated,
        authorId: authorId,
        session: session,
        newPhotos: newWaypoint.localPhotos,
        removedFilenames: removedFilenames,
        removedPendingPaths: newWaypoint.removedPendingPhotos,
      );
    }

    return updated;
  }

  Future<void> delete(Waypoint waypoint) async {
    final api = ref.read(apiProvider);
    final session = PhotoWriteSession(
      api,
      currentEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
    );
    final actor = ref.read(authProvider).value?.actorId ?? waypoint.author;
    await api.delete(session.route('/waypoint/${waypoint.id}'));
    await ref
        .read(photoMutationServiceProvider)
        .drop(
          PhotoTarget.waypoint(waypoint.id),
          actor,
          serverBaseUrl: session.baseUrl,
        );
  }

  Future<Waypoint> _uploadPhotos(
    Waypoint waypoint, {
    required String authorId,
    required PhotoWriteSession session,
    bool retainPhotoReceipts = false,
    required List<String> newPhotos,
    required List<String> removedFilenames,
    List<String> removedPendingPaths = const [],
  }) async {
    session.check();
    final result = await ref
        .read(photoMutationServiceProvider)
        .apply(
          target: PhotoTarget.waypoint(waypoint.id),
          actorId: authorId,
          serverBaseUrl: session.baseUrl,
          retryImmediately: !retainPhotoReceipts,
          removedPendingPaths: removedPendingPaths,
          newPhotos: newPhotos,
          removedPhotos: removedFilenames,
          existingPhotos: waypoint.photos,
        );
    rejectedPhotoCount = result.rejectedCount;
    final saved = waypoint.copyWith(
      removedPendingPhotos: const [],
      photos: result.photos,
      localPhotos: result.pendingPaths,
    );
    if (!result.pending && !retainPhotoReceipts) {
      await ref
          .read(photoMutationServiceProvider)
          .acknowledge(
            PhotoTarget.waypoint(saved.id),
            authorId,
            serverBaseUrl: session.baseUrl,
          );
    }
    return saved;
  }

  Future<Waypoint> _uploadLegacyPhotos(
    Waypoint waypoint,
    List<String> newPhotos,
    PhotoWriteSession session,
  ) async {
    final formData = FormData();
    for (final path in newPhotos) {
      formData.files.add(
        MapEntry(
          'photos',
          await MultipartFile.fromFile(
            path,
            filename: File(path).uri.pathSegments.last,
          ),
        ),
      );
    }
    final response = await session.api.post(
      session.route('/waypoint/${waypoint.id}/file'),
      data: formData,
    );
    return Waypoint.fromJson(response.data);
  }
}
