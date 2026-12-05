import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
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
    PhotoWriteSession? writeSession,
  }) async {
    final session =
        writeSession ??
        PhotoWriteSession(
          ref.read(apiProvider),
          currentEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
        );
    rejectedPhotoCount = 0;
    final response = await createMetadata(
      waypoint,
      authorId: authorId,
      trailId: trailId,
      session: session,
    );
    final created = Waypoint.fromJson(response);

    if (waypoint.localPhotos.isEmpty) return created;

    // Past this line the record EXISTS server-side. Any failure below must
    // therefore surface the created record rather than looking like "the
    // waypoint was never created" -- see [WaypointPhotoUploadException].
    try {
      return await _uploadPhotos(
        created,
        authorId: authorId,
        session: session,
        newPhotos: waypoint.localPhotos,
        removedFilenames: const [],
      );
    } catch (e) {
      throw WaypointPhotoUploadException(created, e);
    }
  }

  /// The capture queue stamps the raw ID before decoding or sending photos.
  Future<Map<String, dynamic>> createMetadata(
    Waypoint waypoint, {
    required String authorId,
    required String trailId,
    required PhotoWriteSession session,
  }) {
    final body = waypoint.toJson()
      ..remove('id')
      ..remove('collectionId')
      ..remove('collectionName')
      ..remove('created')
      ..remove('updated')
      ..remove('expand')
      ..remove('photos')
      ..['author'] = authorId
      ..['trail'] = trailId;
    return photoMetadataWrite(
      session.api.put(session.route('/waypoint'), data: body),
      waypoint.toJson(),
    );
  }

  Future<Waypoint> updateWaypoint(
    Waypoint oldWaypoint,
    Waypoint newWaypoint, {
    required String authorId,
    PhotoWriteSession? writeSession,
  }) async {
    final session =
        writeSession ??
        PhotoWriteSession(
          ref.read(apiProvider),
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
      session.api.post(
        session.route('/waypoint/${newWaypoint.id}'),
        data: body,
      ),
      newWaypoint.toJson(),
    );
    session.check();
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

  Future<void> delete(
    Waypoint waypoint, {
    PhotoWriteSession? writeSession,
  }) async {
    final session =
        writeSession ??
        PhotoWriteSession(
          ref.read(apiProvider),
          currentEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
        );
    final actor = ref.read(authProvider).value?.actorId ?? waypoint.author;
    await session.api.delete(session.route('/waypoint/${waypoint.id}'));
    session.check();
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
    if (!result.pending) {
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
}
