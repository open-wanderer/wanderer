/// App-owned storage for photos attached to a trail that has not yet
/// uploaded (synced) to the server.
///
/// `image_picker` (and OS share sheets) hand back paths into an OS-purgeable
/// cache -- the OS is free to reclaim that space at any time, and an
/// unsynced trail can sit on-device for days on a multi-day hike. Without a
/// copy into app-owned storage here, a picked photo can be gone by the time
/// the sync drain runs.
///
/// Root: `<app-docs>/unsynced/<accountId>/<localId>/`, deliberately named
/// distinctly from `library/` (downloaded trails, see
/// `trail_download_service.dart`) so [deleteUnsyncedPhotoDir] and
/// [sweepOrphanedUnsyncedPhotos] can target it without ever touching a
/// downloaded trail's files -- `account_data_purge.dart`'s
/// `accountScopedDirNames` doc comment reasons about
/// `library`/`regions`/`map_cache` the same way.
///
/// The `<accountId>` segment exists because a destructive action must be
/// scoped by the identity it actually destroys. An earlier layout had no
/// account component at all, so `<appDocs>/unsynced/<localId>/` was
/// literally the same directory for every account, and one account's Delete
/// could recursively remove another account's un-uploaded photos. There is
/// deliberately NO migration and no first-launch cleanup for that old
/// one-level layout -- any leftover `unsynced/<localId>/` directory is
/// simply never read again.
///
/// Every path below is built with `p.join` -- never string interpolation.
/// `trail_download_service.dart`'s `'${appDir.path}/library/$trailId'`
/// interpolation style is deliberately NOT reused.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wanderer/util/local/id.dart';
import 'package:wanderer/store/app_photo_paths.dart';

/// Root of all unsynced-trail photo storage: `<appDocsPath>/unsynced`.
String unsyncedPhotoRoot(String appDocsPath) {
  return p.join(appDocsPath, 'unsynced');
}

/// Directory holding [accountId]'s unsynced photo storage.
///
/// [accountId] is a PocketBase-issued [UserEntity.id], routed through
/// [recordIdDirSegment] (not [localIdDirSegment], which is reserved for
/// device-minted ids) before any path is built, so a tampered or malformed
/// account id throws [ArgumentError] before any filesystem call happens --
/// the same discipline extended one level up.
String unsyncedAccountPhotoDir(String appDocsPath, String accountId) {
  return p.join(unsyncedPhotoRoot(appDocsPath), recordIdDirSegment(accountId));
}

/// Directory holding [localId]'s trail-level photo copies, nested under
/// [accountId]'s account directory.
///
/// [localId] is routed through [localIdDirSegment] before any path is
/// built, so a tampered or malformed id throws [ArgumentError] before any
/// filesystem call happens. Parameter order is always
/// `appDocsPath, accountId, localId` across every builder and every caller
/// in this file, so a two-string call site cannot silently transpose them.
String unsyncedTrailPhotoDir(
  String appDocsPath,
  String accountId,
  String localId,
) {
  return p.join(
    unsyncedAccountPhotoDir(appDocsPath, accountId),
    localIdDirSegment(localId),
  );
}

/// Directory holding a single waypoint's photo copies, nested under
/// [accountId]'s and [localId]'s trail directory.
///
/// [accountId], [localId] and [waypointLocalKey] are all routed through
/// their respective validators before any path is built.
String unsyncedWaypointPhotoDir(
  String appDocsPath,
  String accountId,
  String localId,
  String waypointLocalKey,
) {
  return p.join(
    unsyncedTrailPhotoDir(appDocsPath, accountId, localId),
    'waypoints',
    localIdDirSegment(waypointLocalKey),
  );
}

/// Result of [reconcileLocalPhotos]: the kept photo paths, in the same
/// order as the caller's `desiredPaths`, and a count of photos that failed
/// to copy and were dropped.
class LocalPhotoCopyResult {
  const LocalPhotoCopyResult({
    required this.paths,
    required this.failedCount,
    this.createdPaths = const [],
  });

  final List<String> paths;
  final int failedCount;

  /// Only this invocation's new unique copies, not retained sources.
  final List<String> createdPaths;
}

/// Copies every entry of [desiredPaths] into [dir] (creating it recursively
/// if absent), removes any file left in [dir] that is no longer wanted, and
/// returns the kept paths in [desiredPaths]'s order.
///
/// A kept path is not recopied. Each new pick gets its own directory, so a
/// later same-name pick can never alias a snapshotted path or upload receipt.
/// The leaf stays the original basename for the Asset request.
///
/// During a capture save, pass [removeStale] as false: the old ObjectBox row
/// is still authoritative until the write commits. The caller can clean up
/// a committed removal when idle; an in-flight drain keeps the old bytes
/// until retirement/discard. Those bytes alone do not requeue the pick.
///
/// **Per-photo failures never abort the batch.** A missing source, a full
/// disk, or a permission error is caught, counted in
/// [LocalPhotoCopyResult.failedCount], and the photo is dropped -- never
/// raised back to the caller, and this function never falls back to the
/// original picker path. This deliberately INVERTS `trail_download_service.dart`'s
/// abort-and-delete-everything polarity on purpose: a trail's recorded
/// track is irreplaceable, a photo is not, and disk pressure -- the most
/// likely cause of a copy failure -- is exactly when the OS cache purge
/// that motivated this whole util is most likely to have already
/// happened.
///
/// The directory operations obey the same contract: a failure
/// to create [dir] is reported as `failedCount == desiredPaths.length` with
/// no kept paths, and either directory listing degrades to empty. This
/// function raises nothing at all -- the only way its caller learns of a
/// failure is [LocalPhotoCopyResult.failedCount].
Future<LocalPhotoCopyResult> reconcileLocalPhotos({
  required String dir,
  required List<String> desiredPaths,
  bool removeStale = true,
  String? documentsPath,
}) async {
  final directory = Directory(dir);

  // The directory calls are inside the contract, not outside
  // it. `create`/`listSync` used to sit outside any try, so a permission or
  // I/O error on one of them threw straight past `_copyPhotosForLocalSave`
  // into `_onSave`'s generic catch -- the hiker saw `error_saving_trail`
  // (the whole save failed) instead of `photo_copy_failed_toast(n)`, which
  // is precisely the failure mode the `failedCount` machinery exists to
  // report. "Per-photo failures never abort the batch" is only true if the
  // batch's own setup cannot abort it either.
  try {
    if (documentsPath != null &&
        (!_isExactDocumentsPath(documentsPath) ||
            !p.isWithin(unsyncedPhotoRoot(documentsPath), dir) ||
            !_isExactPhotoEntry(
              documentsPath,
              dir,
              FileSystemEntityType.directory,
              allowMissing: true,
            ))) {
      return LocalPhotoCopyResult(
        paths: const [],
        failedCount: desiredPaths.length,
      );
    }
    if (!await directory.exists()) {
      await directory.create(recursive: true);
    }
  } catch (_) {
    // No destination directory means no photo can be copied. Count every
    // one of them as failed and return no kept paths -- the honest
    // `failedCount` the caller's toast is built on. Nothing to reconcile
    // away either: a directory that does not exist holds no stale files.
    return LocalPhotoCopyResult(
      paths: const [],
      failedCount: desiredPaths.length,
    );
  }

  final keptPaths = <String>[];
  final createdPaths = <String>[];
  var failedCount = 0;

  for (final sourcePath in desiredPaths) {
    if (p.isWithin(dir, sourcePath)) {
      if (documentsPath == null ||
          _isExactPhotoEntry(
            documentsPath,
            p.normalize(sourcePath),
            FileSystemEntityType.file,
          )) {
        keptPaths.add(sourcePath);
      } else {
        failedCount++;
      }
      continue;
    }
    if (documentsPath != null &&
        p.isWithin(unsyncedPhotoRoot(documentsPath), sourcePath)) {
      failedCount++;
      continue;
    }
    Directory? slot;
    try {
      final name = fileNameSegment(p.basename(sourcePath));
      slot = await directory.createTemp('.pick-');
      final destPath = p.join(slot.path, name);
      await File(sourcePath).copy(destPath);
      keptPaths.add(destPath);
      createdPaths.add(destPath);
    } catch (_) {
      try {
        await slot?.delete(recursive: true);
      } on FileSystemException {
        // A partial slot will be reclaimed with the capture.
      }
      // Never raise this failure back to the caller, never fall back to
      // the picker path -- see doc comment above.
      failedCount++;
    }
  }

  // Delete any file already inside `dir` that is not in the kept set, so a
  // re-save that removed a photo also removes its copy.
  //
  // Canonicalized on BOTH sides, not compared raw. A desired path is kept
  // verbatim when `p.isWithin(dir, sourcePath)` is true, and `isWithin`
  // normalizes -- `dir/./photo.jpg`, `dir//photo.jpg`, a trailing-separator
  // `dir` all pass -- while `listSync().path` does not. Any non-canonical
  // spelling of an in-dir path was therefore returned to the caller as
  // "kept" AND deleted from disk in the same call, leaving the entity
  // pointing at a file that no longer exists. Silently, since both loops
  // swallow their errors and nothing increments `failedCount`.
  final keptSet = keptPaths.map(p.canonicalize).toSet();
  if (removeStale) {
    for (final entry in _listSyncBestEffort(directory)) {
      final isSlot =
          entry is Directory && p.basename(entry.path).startsWith('.pick-');
      if (entry is! File && !isSlot) continue;
      final path = p.canonicalize(entry.path);
      if (keptSet.contains(path) ||
          (isSlot && keptSet.any((kept) => p.isWithin(path, kept)))) {
        continue;
      }
      try {
        entry.deleteSync(recursive: isSlot);
      } catch (_) {
        // Best-effort -- a stray file that fails to delete is harmless.
      }
    }
  }

  return LocalPhotoCopyResult(
    paths: keptPaths,
    failedCount: failedCount,
    createdPaths: createdPaths,
  );
}

/// [Directory.listSync], degrading to an empty listing instead of throwing
///
/// Both of [reconcileLocalPhotos]'s listings are advisory, and both must
/// obey its "never raise back to the caller" contract:
/// - the first builds `reservedNames`, so an empty listing only costs
///   collision detection against pre-existing files -- and the copy that
///   would collide is itself inside a try that counts the failure;
/// - the second drives the stale-file cleanup, so an empty listing only
///   leaves a stale file on disk, which the next successful save reconciles
///   away.
///
/// Neither can be allowed to abort the save. See [reconcileLocalPhotos]'s
/// doc comment for why this file inverts `trail_download_service.dart`'s
/// abort-everything polarity.
List<FileSystemEntity> _listSyncBestEffort(Directory directory) {
  try {
    return directory.listSync(followLinks: false);
  } catch (_) {
    return const [];
  }
}

/// Returns every entry of [pickedPaths] that is NOT already inside
/// [unsyncedDir], preserving input order.
///
/// A path in this capture's directory belongs to the queue, not the generic
/// editor upload: it may already have a keyed receipt or still be queued.
///
/// Diffing on LOCATION rather than on filename is required, not a style
/// choice: PocketBase renames every uploaded file, so `trail.photos`'
/// server-side filenames can never equal a local basename. A basename diff
/// against `trail.photos` (the review's first suggested fix) would exclude
/// nothing, and every save in the `alreadyUploaded` window would keep
/// doubling the server-side photo set.
///
/// Pure -- no I/O, no filesystem check that [pickedPaths] actually exist.
List<String> photosNotYetOnServer({
  required String unsyncedDir,
  required List<String> pickedPaths,
}) {
  return pickedPaths.where((path) => !p.isWithin(unsyncedDir, path)).toList();
}

/// The accepted capture references, in selection order. Recognize earlier
/// mobile container paths but never follow links out of the owned directory.
List<String> ownedUnsyncedPhotoPaths(
  String documents,
  String directory,
  Iterable<String> stored,
) {
  if (!_isExactDocumentsPath(documents) ||
      !p.isWithin(unsyncedPhotoRoot(documents), directory))
    return [];
  final paths = <String>[];
  for (final source in stored) {
    try {
      final path = p.normalize(resolvePhotoPath(documents, source));
      if (p.isWithin(directory, path) &&
          (!p.isAbsolute(source) ||
              p.normalize(source) == path ||
              p.isWithin(documents, source) ||
              _isAbsentAtLiteralPath(source)) &&
          _isExactPhotoEntry(documents, path, FileSystemEntityType.file)) {
        paths.add(path);
      }
    } on ArgumentError {
      // A cached file or malformed reference isn't an accepted capture pick.
    }
  }
  return paths;
}

/// Cleans removed waypoint sources without reaching outside this capture.
Future<void> deleteUnsyncedPhotoFiles(
  String accountId,
  String localId,
  Iterable<String> paths, {
  String? documentsPath,
  Iterable<String> keep = const [],
}) async {
  final documents =
      documentsPath ?? (await getApplicationDocumentsDirectory()).path;
  final directory = unsyncedTrailPhotoDir(documents, accountId, localId);
  final retained = ownedUnsyncedPhotoPaths(documents, directory, keep).toSet();
  for (final resolved in ownedUnsyncedPhotoPaths(documents, directory, paths)) {
    if (retained.contains(resolved)) continue;
    try {
      File(resolved).deleteSync();
    } on FileSystemException {
      // Best-effort, like whole-capture cleanup after retirement.
    }
  }
}

/// Keeps references outside the exact waypoint subtree being discarded.
///
/// A portable path is relative to this documents root. A legacy absolute
/// path outside it may represent a current pick via [resolvePhotoPath], but
/// only if no entry exists at its literal path. This is reference cleanup,
/// not permission to touch files under the old root.
List<String> waypointPhotoRefsAfterDiscard(
  String documents,
  String accountId,
  String localId,
  List<String> storedPaths,
) {
  if (!_isExactDocumentsPath(documents)) return storedPaths;
  final String waypointDir;
  try {
    waypointDir = p.join(
      unsyncedTrailPhotoDir(documents, accountId, localId),
      'waypoints',
    );
  } on ArgumentError {
    return storedPaths;
  }

  return storedPaths.where((stored) {
    if (p.normalize(stored) != stored || stored.contains('\x00')) return true;
    final absolute = p.isAbsolute(stored);
    if (!absolute && p.split(stored).firstOrNull != 'unsynced') return true;
    var path = absolute ? stored : p.join(documents, stored);
    if (absolute && !p.isWithin(documents, stored)) {
      if (!_isAbsentAtLiteralPath(stored)) return true;
      path = resolvePhotoPath(documents, stored);
    }
    return !p.isWithin(waypointDir, path) ||
        !_isExactPhotoEntry(documents, path, FileSystemEntityType.file);
  }).toList();
}

bool _isAbsentAtLiteralPath(String absolutePath) {
  // POSIX PathNotFoundException means ENOENT. On Windows it also includes
  // bad names and network paths, so do not infer absence there.
  if (Platform.isWindows) return false;

  final parts = p.split(absolutePath);
  var path = parts.first;
  for (final part in parts.skip(1)) {
    path = p.join(path, part);
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.directory) continue;
    if (type != FileSystemEntityType.notFound) return false;
    // typeSync also returns notFound on lookup errors. Reading the link
    // target does not follow the final component and exposes the OS error.
    try {
      Link(path).targetSync();
    } on PathNotFoundException {
      return true;
    } on FileSystemException {
      return false;
    }
    return false;
  }
  return false;
}

bool _isExactDocumentsPath(String path) =>
    p.isAbsolute(path) && p.normalize(path) == path && !path.contains('\x00');

// Trust the platform documents root (which may itself be an OS alias), but
// never walk links below it. Callers have already checked path containment.
bool _isExactPhotoEntry(
  String documents,
  String path,
  FileSystemEntityType leafType, {
  bool allowMissing = false,
}) {
  var parent = documents;
  final parts = p.split(p.relative(path, from: documents));
  try {
    for (final (index, part) in parts.indexed) {
      final child = p.join(parent, part);
      final type = FileSystemEntity.typeSync(child, followLinks: false);
      if ((allowMissing || leafType == FileSystemEntityType.file) &&
          type == FileSystemEntityType.notFound) {
        // Detach already-missing picks too, but typeSync also says notFound
        // on lookup errors. Verify absence without following any links.
        return !Directory(parent)
            .listSync(followLinks: false)
            .any((entry) => entry.path == child);
      }
      final expected = index == parts.length - 1
          ? leafType
          : FileSystemEntityType.directory;
      if (type != expected) return false;
      parent = child;
    }
  } on FileSystemException {
    return false;
  }
  return true;
}

/// Deletes [accountId]'s [localId] unsynced photo directory (and its
/// `waypoints/` subtree) recursively, if present. Used both on a successful
/// drain and on an unsynced-trail delete.
///
/// Discard supplies its already captured [documentsPath] so file cleanup
/// uses the same root as the row write, without traversing symlinked parents.
///
/// Best-effort: a failure to delete is swallowed, matching
/// `account_data_purge.dart`'s discipline for this kind of best-effort
/// on-disk cleanup. [accountId] and [localId] are still validated via
/// [unsyncedTrailPhotoDir] before that try/catch begins, so a malformed id
/// is a caller bug that surfaces as an [ArgumentError], not a silently
/// swallowed no-op.
///
/// An earlier layout resolved `<appDocs>/unsynced/<localId>/` with no
/// account component at all -- so when account B's Delete button routed
/// here carrying a `localId` still owned by account A (`savedByUserIds`
/// scoping let a shared row hand B a `localId`/`failed` `syncState` that
/// were actually A's), this function recursively deleted account A's
/// un-uploaded photos and reported success. The account segment makes that
/// directory structurally unreachable across accounts.
Future<void> deleteUnsyncedPhotoDir(
  String accountId,
  String localId, {
  String? documentsPath,
}) async {
  final root = documentsPath ?? (await getApplicationDocumentsDirectory()).path;
  final dir = Directory(unsyncedTrailPhotoDir(root, accountId, localId));
  try {
    final exists = documentsPath == null
        ? await dir.exists()
        : _isExactDocumentsPath(root) &&
              _isExactPhotoEntry(
                root,
                dir.path,
                FileSystemEntityType.directory,
              );
    if (exists) {
      await dir.delete(recursive: true);
    }
  } catch (_) {
    // Best-effort -- a failure to delete here must never crash the caller.
  }
}

/// Deletes every second-level (account/localId) directory under
/// `<app-docs>/unsynced` whose basename is a local id absent from
/// [keepLocalIds], and returns how many were deleted.
///
/// The caller supplies [keepLocalIds] from live not-yet-synced rows across
/// ALL accounts (`local_trail_store.dart`'s `unsyncedLocalIds` is
/// deliberately not account-scoped, so a signed-out account's pending
/// photos are never swept), so a row still in the `uploading` state after a
/// crash keeps its photos for the resume, while a directory leaked
/// by a crash between "server accepted" and "local files deleted" is
/// reclaimed.
///
/// Two levels are enumerated, never more and never fewer: the immediate
/// children of the unsynced root are always treated as ACCOUNT directories
/// and are never deletion CANDIDATES, and only THEIR immediate children --
/// where `isLocalId(basename)` is true -- are candidates for deletion. An
/// account directory left EMPTY once its candidates are gone is reclaimed
/// (non-recursively, so a file that landed in the meantime is never
/// destroyed) and is not counted in the return value -- that is a
/// reclamation of an empty inode, not a widening of what this sweep
/// considers deletable. The `isLocalId` term is load-bearing: it is what
/// keeps this sweep off a `waypoints/` directory sitting at the second
/// level, and off the contents of any pre-existing one-level
/// `unsynced/<localId>/` directory. Such a legacy directory is deliberately
/// left alone forever, not "helpfully" reclaimed by widening this sweep to
/// look at it.
///
/// This can never reach `library/`, `regions/`, `map_cache/` or
/// `objectbox/`. Best-effort throughout: a failure to list the
/// root, an account directory, or to delete any one local-id directory, is
/// swallowed so it can never abort the sweep or throw.
Future<int> sweepOrphanedUnsyncedPhotos({
  required Set<String> keepLocalIds,
}) async {
  var deletedCount = 0;
  try {
    final appDir = await getApplicationDocumentsDirectory();
    final root = Directory(unsyncedPhotoRoot(appDir.path));
    if (!await root.exists()) return 0;

    for (final accountEntry in root.listSync()) {
      if (accountEntry is! Directory) continue;
      try {
        for (final entry in accountEntry.listSync()) {
          if (entry is! Directory) continue;
          final name = p.basename(entry.path);
          if (!isLocalId(name)) continue;
          if (keepLocalIds.contains(name)) continue;
          try {
            await entry.delete(recursive: true);
            deletedCount++;
          } catch (_) {
            // Best-effort -- one bad directory must never stop the sweep.
          }
        }

        // An account directory is never a deletion CANDIDATE
        // (the two-level rule above is what keeps this sweep off the legacy
        // one-level layout), but an EMPTY one has nothing left to protect.
        // Without this, every account that ever saved an unsynced photo
        // leaves a permanent inode behind -- including accounts that have
        // been signed out and whose `UserEntity` row is long gone
        // (`current_account.dart` enforces at most one `UserEntity`, so a
        // departed account has no representation anywhere to sweep by).
        // `deleteSync()` without `recursive`, deliberately: it deletes an
        // empty directory and throws on a non-empty one, so a file that
        // landed between the listing and this call is never destroyed.
        if (accountEntry.listSync().isEmpty) {
          accountEntry.deleteSync();
        }
      } catch (_) {
        // Best-effort -- one unreadable account directory must never abort
        // the sweep of the others.
      }
    }
  } catch (_) {
    // Best-effort -- a failure to even list the root must never throw.
  }
  return deletedCount;
}
