import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/deferred_photo_session_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/store/app_photo_paths.dart';
import 'package:wanderer/store/current_account.dart';
import 'package:wanderer/store/local_trail_store.dart';
import 'package:wanderer/util/local/id.dart';

/// Keep the row and its per-target journals on the same retry clock.
final photoQueueClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

final photoMutationServiceProvider = Provider<PhotoMutationService>((ref) {
  return PhotoMutationService(
    api: ref.watch(apiProvider),
    now: ref.watch(photoQueueClockProvider),
    sessionEpoch: () =>
        ref.mounted ? ref.read(apiProvider.notifier).sessionEpoch : -1,
    currentAccountId: () =>
        ref.mounted ? currentAccountId(ref.read(objectBoxProvider)) : null,
    onSessionInvalid: (error) async {
      if (ref.mounted)
        await ref.read(authProvider.notifier).signOutIfSessionInvalid(error);
    },
    hasQueuedTarget: (target, actor, base) {
      final store = ref.read(objectBoxProvider);
      final user = store.box<UserEntity>().getAll().firstOrNull;
      if (user == null ||
          user.actorId != actor ||
          '${user.serverUrl.replaceAll(RegExp(r'/+$'), '')}/api/v1' != base)
        return true;
      return hasQueuedPhotoTarget(
        store,
        accountId: user.id,
        kind: target.kind,
        targetId: target.id,
      );
    },
    onCancelledSources: (target, actor, base, paths) {
      final store = ref.read(objectBoxProvider);
      final user = store.box<UserEntity>().getAll().firstOrNull;
      if (user == null ||
          user.actorId != actor ||
          '${user.serverUrl.replaceAll(RegExp(r'/+$'), '')}/api/v1' != base)
        return;
      removeQueuedPhotoSources(
        store,
        accountId: user.id,
        kind: target.kind,
        targetId: target.id,
        paths: paths,
      );
    },
    canSend: (base, actor) {
      if (!ref.mounted || ref.read(apiProvider).options.baseUrl != base)
        return false;
      if (ref.read(deferredPhotoSessionProvider).blocks(base, actor))
        return false;
      final store = ref.read(objectBoxProvider);
      final accountId = currentAccountId(store);
      if (accountId == null) return false;
      final query = store
          .box<UserEntity>()
          .query(UserEntity_.id.equals(accountId))
          .build();
      final user = query.findFirst();
      query.close();
      return user?.actorId == actor &&
          '${user!.serverUrl.replaceAll(RegExp(r'/+$'), '')}/api/v1' == base;
    },
  );
});

class PhotoMutationResult {
  final List<String> photos;
  final bool pending;
  final List<String> pendingPaths;
  final List<String> completedPaths;

  /// Exact journal copy path -> confirmed Asset reference, excluding capture
  /// sources and any upload subject to cancellation or deletion.
  final Map<String, String> editorUploadReceipts;
  final String? coverPhoto;

  /// Managed path of a selected cover that still awaits upload in this job.
  final String? pendingCoverPath;
  final bool madeProgress;
  final int rejectedCount;
  final bool dropped;
  final bool confirmedDeleted;
  final DateTime? nextAttemptAt;
  const PhotoMutationResult(
    this.photos, {
    required this.pending,
    this.pendingPaths = const [],
    this.completedPaths = const [],
    this.editorUploadReceipts = const {},
    this.coverPhoto,
    this.pendingCoverPath,
    this.madeProgress = false,
    this.rejectedCount = 0,
    this.dropped = false,
    this.confirmedDeleted = false,
    this.nextAttemptAt,
  });
}

/// Exact row proof for an individual capture's route or waypoint write.
class QueuedPhotoWrite {
  const QueuedPhotoWrite({
    required this.directory,
    required this.isCurrent,
    required this.currentSources,
    required this.persistReceipt,
    required this.retry,
  });

  final String directory;
  final bool Function() isCurrent;
  final List<String> Function() currentSources;
  final bool Function(PhotoMutationResult) persistReceipt;
  final bool retry;
}

/// Durable Asset intents, with a separate lock and retry schedule per target.
class PhotoMutationService {
  final Dio api;
  final Future<Directory> Function() documentsDirectory;
  final bool Function(String baseUrl, String actorId)? canSend;
  final int Function()? sessionEpoch;
  final String? Function()? currentAccountId;
  final Future<void> Function(Object error)? onSessionInvalid;
  final DateTime Function() now;
  final void Function(PhotoTarget, String, String, List<String>)?
  onCancelledSources;
  // Provider invalidation must not give another instance concurrent file access.
  static final _locks = <String, Future<void>>{};
  static final _scopeEpoch = <String, int>{};
  static final _closedScopes = <String>{};
  static final _uploadRandom = Random.secure();
  final bool Function(PhotoTarget, String actorId, String baseUrl)?
  hasQueuedTarget;

  PhotoMutationService({
    required this.api,
    this.documentsDirectory = getApplicationDocumentsDirectory,
    this.canSend,
    this.sessionEpoch,
    this.currentAccountId,
    this.onSessionInvalid,
    this.onCancelledSources,
    this.hasQueuedTarget,
    this.now = DateTime.now,
  });

  Future<T> _locked<T>(
    File file,
    Future<T> Function() work, {
    bool allowClosed = false,
  }) {
    final scope = file.parent.path, epoch = _scopeEpoch[file.parent.path] ?? 0;
    final closed = _closedScopes.contains(scope);
    final result = (_locks[file.path] ?? Future.value()).then((_) {
      if (!allowClosed &&
          (closed ||
              _closedScopes.contains(scope) ||
              (_scopeEpoch[scope] ?? 0) != epoch))
        throw StateError('Photo scope removed');
      return work();
    });
    final tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _locks[file.path] = tail;
    tail.then((_) {
      if (identical(_locks[file.path], tail)) _locks.remove(file.path);
    });
    return result;
  }

  String _scope(String base, String actor) =>
      base64Url.encode(utf8.encode('$base\n$actor')).replaceAll('=', '');

  File _targetFile(
    String docs,
    PhotoTarget target,
    String actor,
    String base,
  ) => File(
    p.join(
      docs,
      'photo-mutations',
      _scope(base, actor),
      '${target.kind}-${recordIdDirSegment(target.id)}.json',
    ),
  );

  Map<String, dynamic>? _snapshot(File file) {
    try {
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final value = jsonDecode(file.readAsStringSync());
      if (value is Map<String, dynamic> &&
          value['kind'] is String &&
          value['id'] is String &&
          value['files'] is List &&
          (value['files'] as List).every(
            (entry) => entry is Map<String, dynamic>,
          ) &&
          value['removed'] is List) {
        return value;
      }
    } on FileSystemException {
      // The file may have been acknowledged since enumeration.
    } on FormatException {
      // A damaged journal isn't proof of due work or ownership.
    }
    return null;
  }

  bool _matches(
    Map<String, dynamic> job,
    PhotoTarget target,
    String actor,
    String base,
  ) =>
      job['base'] == base &&
      job['actor'] == actor &&
      job['kind'] == target.kind &&
      job['id'] == target.id;

  String? _queueSource(Map<String, dynamic> entry, String docs) {
    final source = entry['source'];
    if (source is! String) return null;
    try {
      final stored = storePhotoPath(docs, source);
      if (p.split(stored).firstOrNull == 'unsynced')
        return p.join(docs, stored);
    } on ArgumentError {
      // Standalone picker path, not a capture receipt.
    }
    return null;
  }

  bool _ownedEntry(Map<String, dynamic> entry, String docs, String directory) {
    final source = _queueSource(entry, docs);
    return source != null && p.isWithin(directory, source);
  }

  /// Called synchronously inside the retirement transaction. The journal is
  /// atomically replaced; a live target writer may still publish a receipt.
  bool hasCaptureReceipt(
    PhotoTarget target, {
    required String actorId,
    required String base,
    required String documents,
    required String directory,
  }) {
    final file = _targetFile(documents, target, actorId, base);
    if (_locks.containsKey(file.path)) return true;
    final job = _snapshot(file);
    return job != null &&
        _matches(job, target, actorId, base) &&
        _files(job).any((entry) => _ownedEntry(entry, documents, directory));
  }

  String _hash(String value) {
    var hash = 2166136261, other = 0x9e3779b9;
    for (final unit in utf8.encode(value)) {
      hash = ((hash ^ unit) * 16777619) & 0xffffffff;
      other = ((other ^ unit) * 2246822519) & 0xffffffff;
    }
    return '${hash.toRadixString(16).padLeft(8, '0')}${other.toRadixString(16).padLeft(8, '0')}';
  }

  String _newUploadKey() => List.generate(
    16,
    (_) => _uploadRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  List<Map<String, dynamic>> _files(Map<String, dynamic> job) =>
      (job['files'] as List).cast<Map<String, dynamic>>();
  bool _waiting(Map<String, dynamic> entry) =>
      entry['photo'] == null &&
      entry['rejected'] != true &&
      entry['cancelled'] != true;
  bool _queueOwned(Map<String, dynamic> job) =>
      job['queueOwned'] == true ||
      _files(job).any(
        (entry) =>
            entry['source'] is String &&
            p.split(entry['source'] as String).contains('unsynced'),
      );
  bool _pending(Map<String, dynamic> job) =>
      _files(job).any(_waiting) ||
      (job['removed'] as List).isNotEmpty ||
      job['coverPending'] == true;
  String _basename(String photo) => Uri.parse(photo).pathSegments.last;
  void _cancelCover(Map<String, dynamic> job) {
    job['coverPending'] = false;
    job.remove('cover');
    job.remove('resolvedCover');
  }

  Future<File> _file(PhotoTarget target, String actor, String base) async {
    final docs = (await documentsDirectory()).path;
    return _targetFile(docs, target, actor, base);
  }

  Future<List<File>> _jobs(String actor, String base) async {
    final dir = (await _file(
      const PhotoTarget.trail('scope'),
      actor,
      base,
    )).parent;
    if (!_exactScopeDirectory(dir)) return [];
    return [
      await for (final entry in dir.list(followLinks: false))
        if (entry is File && entry.path.endsWith('.json')) entry,
    ];
  }

  // The platform's documents root may be an alias; do not traverse links at
  // the journal root or from one journal scope to another.
  bool _exactScopeDirectory(Directory scope) =>
      FileSystemEntity.typeSync(scope.parent.path, followLinks: false) ==
          FileSystemEntityType.directory &&
      FileSystemEntity.typeSync(scope.path, followLinks: false) ==
          FileSystemEntityType.directory;

  Future<void> _write(File file, Map<String, dynamic> job) async {
    if (_closedScopes.contains(file.parent.path) && !_queueOwned(job))
      throw StateError('Photo scope removed');
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(job), flush: true);
    await temporary.rename(file.path);
  }

  Future<void> _delete(String? path, String docs) async {
    if (path == null) return;
    final file = File(resolvePhotoPath(docs, path));
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // A receipt or removed job already makes this copy reclaimable.
    }
  }

  Future<Map<String, dynamic>?> _read(File file, String docs) async {
    if (_closedScopes.contains(file.parent.path))
      throw StateError('Photo scope removed');
    if (!await file.exists()) return null;
    final job = Map<String, dynamic>.from(
      jsonDecode(await file.readAsString()) as Map,
    );
    for (final entry in _files(job)) {
      final oldSource = entry['source'] as String?;
      final oldPath = entry['path'] as String?;
      entry['name'] ??= p.basename(oldSource ?? oldPath ?? 'photo');
      if (oldPath != null) entry['path'] = storePhotoPath(docs, oldPath);
      if (oldSource != null) {
        entry['sourceKey'] ??= _hash(oldSource);
        try {
          entry['source'] = storePhotoPath(docs, oldSource);
        } on ArgumentError {
          entry.remove('source');
        }
      }
      final key = entry['key'] as String;
      if (key.contains('\n')) {
        final parts = key.split('\n');
        entry['key'] = _hash(
          '${entry['source'] ?? parts.first}\n${parts.skip(1).join('\n')}',
        );
      }
      if (job['cover'] != null &&
          (job['cover'] == oldSource || job['cover'] == oldPath))
        job['cover'] = 'pending:${entry['key']}';
      if (entry['copying'] == true) {
        final copy = File(resolvePhotoPath(docs, entry['path'] as String));
        if (!await copy.exists() && entry['source'] is String) {
          final source = File(
            resolvePhotoPath(docs, entry['source'] as String),
          );
          if (await source.exists()) await _copy(source.path, copy.path);
        }
        entry['copying'] = false;
        if (!await copy.exists()) {
          entry['rejected'] = true;
          job['rejectedCount'] = (job['rejectedCount'] as int? ?? 0) + 1;
        }
      }
      if ((entry['rejected'] == true || entry['cancelled'] == true) &&
          job['cover'] == 'pending:${entry['key']}')
        _cancelCover(job);
      if (_waiting(entry)) {
        // Older journals predate keyed uploads. The write below must finish
        // before _flush can send this newly assigned key.
        entry['uploadKey'] ??= _newUploadKey();
      } else {
        await _delete(entry['path'] as String?, docs);
      }
    }
    job['queueOwned'] ??= _files(job).any(
      (entry) =>
          entry['source'] is String &&
          p.split(entry['source'] as String).firstOrNull == 'unsynced',
    );
    await _write(file, job);
    return job;
  }

  Future<void> _copy(String source, String destination) async {
    final copy = File(destination);
    await _locked(File(p.join(copy.parent.path, '.copies')), () async {
      if (_closedScopes.contains(copy.parent.path))
        throw StateError('Photo scope removed');
      final temporary = File('$destination.part');
      await File(source).copy(temporary.path);
      await temporary.rename(destination);
    });
  }

  Future<PhotoMutationResult> apply({
    required PhotoTarget target,
    required String actorId,
    List<String> newPhotos = const [],
    List<String> removedPhotos = const [],
    List<String> removedPendingPaths = const [],
    List<String> existingPhotos = const [],
    String? coverPhoto,
    bool setCover = false,
    String? serverBaseUrl,
    bool replacePendingPhotos = false,
    bool existingPhotosAreAuthoritative = true,
    bool retryImmediately = true,
    QueuedPhotoWrite? capture,
  }) async {
    final base = serverBaseUrl ?? api.options.baseUrl;
    final epoch = sessionEpoch?.call();
    bool current() =>
        sessionEpoch?.call() == epoch &&
        (capture == null ||
            (api.options.baseUrl == base && capture.isCurrent()));
    final file = await _file(target, actorId, base);
    return _locked(file, () async {
      if (!current()) throw StateError('Photo session changed');
      final docs = (await documentsDirectory()).path;
      if (!current()) throw StateError('Photo session changed');
      if (capture != null) {
        final snapshot = _snapshot(file);
        final sources = capture.currentSources();
        if (file.existsSync() &&
            (snapshot == null ||
                !_matches(snapshot, target, actorId, base) ||
                _files(snapshot).any((entry) {
                  final source = _queueSource(entry, docs);
                  return source != null &&
                      !p.isWithin(capture.directory, source);
                }))) {
          // The target filename alone does not authorize consuming another
          // capture's journal (or replacing an unrecognized receipt).
          return PhotoMutationResult(
            existingPhotos,
            pending: sources.isNotEmpty,
          );
        }
        if (sources.isEmpty &&
            (snapshot == null ||
                !_files(snapshot).any(
                  (entry) => _ownedEntry(entry, docs, capture.directory),
                ))) {
          return PhotoMutationResult(existingPhotos, pending: false);
        }
      }
      final job =
          await _read(file, docs) ??
          <String, dynamic>{
            'kind': target.kind,
            'id': target.id,
            'base': base,
            'actor': actorId,
            'files': <dynamic>[],
            'removed': <dynamic>[],
            'photos': <dynamic>[],
          };
      final previousRejections = job['rejectedCount'] as int? ?? 0;
      if (!_pending(job) &&
          existingPhotosAreAuthoritative &&
          !_queueOwned(job)) {
        job['photos'] = List<String>.of(existingPhotos);
        job['removed'] = <String>[];
        job['deleted'] = <String>[];
        job.remove('resolvedCover');
      }
      final files = _files(job);
      final cancelled = removedPendingPaths
          .map((path) => resolvePhotoPath(docs, path))
          .toSet();
      final discarded = files
          .where(
            (entry) => [entry['path'], entry['source']].whereType<String>().any(
              (path) => cancelled.contains(resolvePhotoPath(docs, path)),
            ),
          )
          .toList();
      for (final source in cancelled) {
        String storedSource;
        try {
          storedSource = storePhotoPath(docs, source);
        } on ArgumentError {
          continue;
        }
        if (p.split(storedSource).firstOrNull != 'unsynced' ||
            files.any(
              (entry) =>
                  entry['source'] is String &&
                  resolvePhotoPath(docs, entry['source'] as String) == source,
            ))
          continue;
        final receipt = <String, dynamic>{
          'key': _hash('cancelled:$storedSource'),
          'source': storedSource,
          'sourceKey': _hash(source),
          'name': p.basename(source),
          'cancelled': true,
        };
        files.add(receipt);
        discarded.add(receipt);
        job['queueOwned'] = true;
      }
      for (final entry in discarded) {
        final photo = entry['photo'];
        if (photo is String && !(job['removed'] as List).contains(photo))
          (job['removed'] as List).add(photo);
      }
      if (discarded.any((entry) => job['cover'] == 'pending:${entry['key']}'))
        _cancelCover(job);
      if (_queueOwned(job)) {
        for (final entry in discarded) entry['cancelled'] = true;
      } else {
        files.removeWhere(discarded.contains);
      }
      job['files'] = files;
      await _write(file, job);
      if (discarded.isNotEmpty)
        onCancelledSources?.call(target, actorId, base, [
          for (final entry in discarded)
            if (entry['source'] is String)
              resolvePhotoPath(docs, entry['source'] as String),
        ]);
      for (final entry in discarded)
        await _delete(entry['path'] as String?, docs);
      final photos = (job['photos'] as List).cast<String>();
      final excluded = {
        ...(job['removed'] as List),
        ...(job['deleted'] as List? ?? const []),
      };
      photos.addAll(
        existingPhotos.where(
          (photo) => !photos.contains(photo) && !excluded.contains(photo),
        ),
      );
      var nextFile = job['nextFile'] as int? ?? files.length;
      // Re-read at admission, including after metadata has stamped the row.
      // The previous path can still exist on disk without being selected.
      for (final picked in capture?.currentSources() ?? newPhotos) {
        if (!current()) throw StateError('Photo session changed');
        final source = resolvePhotoPath(docs, picked);
        if (files.any(
          (entry) =>
              entry['cancelled'] == true &&
              entry['source'] is String &&
              resolvePhotoPath(docs, entry['source'] as String) == source,
        ))
          continue;
        if (files.any(
          (entry) =>
              entry['path'] != null &&
              resolvePhotoPath(docs, entry['path'] as String) == source,
        ))
          continue;
        final stat = await File(source).stat();
        if (!current()) throw StateError('Photo session changed');
        if (capture != null &&
            (!p.isWithin(capture.directory, source) ||
                !capture.currentSources().contains(picked) ||
                files.any((entry) => _queueSource(entry, docs) == source))) {
          continue;
        }
        String? storedSource;
        try {
          storedSource = storePhotoPath(docs, source);
        } on ArgumentError {
          /* Picker cache. */
        }
        if (storedSource != null &&
            p.split(storedSource).firstOrNull == 'unsynced')
          job['queueOwned'] = true;
        final key = _hash(
          '${storedSource ?? source}\n${stat.size}\n${stat.modified.microsecondsSinceEpoch}',
        );
        if (files.any((entry) => entry['key'] == key)) continue;
        final path = storePhotoPath(
          docs,
          p.join(
            file.parent.path,
            '${target.kind}-${target.id}-${nextFile++}-${p.basename(source)}',
          ),
        );
        final entry = <String, dynamic>{
          'key': key,
          'uploadKey': _newUploadKey(),
          'sourceKey': _hash(source),
          'path': path,
          'name': p.basename(source),
          'copying': true,
          if (storedSource != null) 'source': storedSource,
        };
        files.add(entry);
        job['files'] = files;
        job['nextFile'] = nextFile;
        if (stat.size > AssetPhotoClient.maxFileBytes) {
          entry['copying'] = false;
          entry['rejected'] = true;
          job['rejectedCount'] = (job['rejectedCount'] as int? ?? 0) + 1;
          await _write(file, job);
          continue;
        }
        await _write(
          file,
          job,
        ); // Reserve the copy before any file can be orphaned.
        await _copy(source, resolvePhotoPath(docs, path));
        entry['copying'] = false;
        await _write(file, job);
      }
      final removed = (job['removed'] as List).cast<String>();
      for (final photo in removedPhotos) {
        if (!removed.contains(photo)) removed.add(photo);
        photos.remove(photo);
      }
      if (setCover) {
        var selection = coverPhoto;
        for (final entry in files) {
          if (selection != null &&
              (entry['sourceKey'] == _hash(selection) ||
                  entry['path'] == selection ||
                  (entry['path'] is String &&
                      resolvePhotoPath(docs, entry['path'] as String) ==
                          selection))) {
            selection = 'pending:${entry['key']}';
            break;
          }
        }
        job['cover'] = selection;
        job['coverPending'] = true;
        if (files.any(
          (entry) =>
              (entry['rejected'] == true || entry['cancelled'] == true) &&
              selection == 'pending:${entry['key']}',
        ))
          _cancelCover(job);
      }
      job['photos'] = photos;
      job['removed'] = removed;
      await _write(file, job);
      final retryOwnedUploads =
          capture != null &&
          capture.retry &&
          files.any(_waiting) &&
          files
              .where(_waiting)
              .every((entry) => _ownedEntry(entry, docs, capture.directory));
      final result = await _flush(
        file,
        job,
        docs,
        retryImmediately: capture == null && retryImmediately,
        retryOwnedUploadsImmediately: retryOwnedUploads,
        isCurrent: current,
        previousRejections: previousRejections,
        initialProgress:
            discarded.isNotEmpty ||
            (job['rejectedCount'] as int? ?? 0) > previousRejections,
      );
      // No interleaving editor can replace this receipt between writing the
      // exact DB acknowledgement and pruning this generation of the journal.
      if (capture != null &&
          !result.dropped &&
          current() &&
          capture.persistReceipt(result) &&
          !result.pending) {
        await _dropFile(file, job, docs);
      }
      return result;
    });
  }

  Future<List<String>> pendingPaths(
    PhotoTarget target,
    String actorId, {
    String? serverBaseUrl,
    List<String> excludeSources = const [],
  }) async {
    final file = await _file(
      target,
      actorId,
      serverBaseUrl ?? api.options.baseUrl,
    );
    return _locked(file, () async {
      final docs = (await documentsDirectory()).path;
      final job = await _read(file, docs);
      return job == null
          ? []
          : _files(job)
                .where(_waiting)
                .where(
                  (entry) => !excludeSources.any(
                    (source) =>
                        entry['source'] is String &&
                        resolvePhotoPath(docs, source) ==
                            resolvePhotoPath(docs, entry['source'] as String),
                  ),
                )
                .map((entry) => resolvePhotoPath(docs, entry['path'] as String))
                .toList();
    });
  }

  /// An atomic, read-only snapshot for a still-mounted capture editor. Only
  /// its known journal copy paths may use this as proof of delivery.
  Map<String, String> confirmedEditorUploads(
    PhotoTarget target, {
    required String actorId,
    required String serverBaseUrl,
    required String documents,
  }) {
    final file = _targetFile(documents, target, actorId, serverBaseUrl);
    if (_closedScopes.contains(file.parent.path) ||
        !_exactScopeDirectory(file.parent)) {
      return const {};
    }
    final job = _snapshot(file);
    if (job == null || !_matches(job, target, actorId, serverBaseUrl)) {
      return const {};
    }
    return _editorUploadReceipts(file, job, documents);
  }

  Map<String, String> _editorUploadReceipts(
    File file,
    Map<String, dynamic> job,
    String documents,
  ) {
    if (job['photos'] is! List || job['kind'] != 'trail') return const {};
    final current = (job['photos'] as List)
        .whereType<String>()
        .map(photoAssetId)
        .nonNulls
        .toSet();
    if (current.isEmpty) return const {};
    final entries = _files(job);
    final excluded = [
      ...(job['removed'] as List),
      if (job['deleted'] is List) ...(job['deleted'] as List),
      for (final entry in entries)
        if (entry['cancelled'] == true ||
            entry['rejected'] == true ||
            _queueSource(entry, documents) != null)
          entry['photo'],
    ].whereType<String>().map(photoAssetId).nonNulls.toSet();
    final prefix = 'trail-${job['id']}-';
    final receipts = <String, String>{};
    for (final entry in entries) {
      final photo = entry['photo'], path = entry['path'];
      if (photo is! String || path is! String) continue;
      final id = photoAssetId(photo);
      if (id == null || !current.contains(id) || excluded.contains(id))
        continue;
      try {
        final copy = resolvePhotoPath(documents, path);
        if (p.dirname(copy) == file.parent.path &&
            p.basename(copy).startsWith(prefix)) {
          receipts[copy] = photo;
        }
      } on ArgumentError {
        // A damaged or migrated path isn't proof for this editor.
      }
    }
    return receipts;
  }

  Future<bool> hasJob(
    PhotoTarget target,
    String actorId, {
    String? serverBaseUrl,
  }) async {
    final file = await _file(
      target,
      actorId,
      serverBaseUrl ?? api.options.baseUrl,
    );
    return _locked(file, file.exists);
  }

  Future<int> pendingCount(String actorId, {String? serverBaseUrl}) async {
    var count = 0;
    for (final file in await _jobs(
      actorId,
      serverBaseUrl ?? api.options.baseUrl,
    )) {
      try {
        final job =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        if (_pending(job)) count++;
      } on FileSystemException {
        /* A completed job may have been pruned. */
      }
    }
    return count;
  }

  Future<void> _dropFile(
    File file,
    Map<String, dynamic>? job,
    String docs,
  ) async {
    if (await file.exists()) await file.delete();
    if (job != null)
      for (final entry in _files(job))
        await _delete(entry['path'] as String?, docs);
  }

  Future<void> drop(
    PhotoTarget target,
    String actorId, {
    String? serverBaseUrl,
  }) async {
    final file = await _file(
      target,
      actorId,
      serverBaseUrl ?? api.options.baseUrl,
    );
    await _locked(file, () async {
      final docs = (await documentsDirectory()).path;
      await _dropFile(file, await _read(file, docs), docs);
    });
  }

  Future<void> acknowledge(
    PhotoTarget target,
    String actorId, {
    String? serverBaseUrl,
    bool queueReceiptsPersisted = false,
  }) async {
    final file = await _file(
      target,
      actorId,
      serverBaseUrl ?? api.options.baseUrl,
    );
    await _locked(file, () async {
      final docs = (await documentsDirectory()).path;
      final job = await _read(file, docs);
      if (job != null &&
          !_pending(job) &&
          (queueReceiptsPersisted || !_queueOwned(job)))
        await _dropFile(file, job, docs);
    });
  }

  Future<void> pruneCompleted(
    PhotoTarget target,
    String actorId, {
    String? serverBaseUrl,
  }) => acknowledge(
    target,
    actorId,
    serverBaseUrl: serverBaseUrl,
    queueReceiptsPersisted: true,
  );
  Future<void> dropScope(String actorId, {String? serverBaseUrl}) async {
    final base = serverBaseUrl ?? api.options.baseUrl;
    final dir = (await _file(
      const PhotoTarget.trail('scope'),
      actorId,
      base,
    )).parent;
    final purge = File(p.join(dir.path, '.scope'));
    await _locked(purge, () async {
      _closedScopes.add(dir.path);
      _scopeEpoch[dir.path] = (_scopeEpoch[dir.path] ?? 0) + 1;
      try {
        // Finish admitted work before enumerating: it may still reserve a job
        // or persist the receipt of an upload already accepted by the server.
        await Future.wait([
          for (final entry in _locks.entries)
            if (p.dirname(entry.key) == dir.path && entry.key != purge.path)
              entry.value,
        ]);
        final docs = (await documentsDirectory()).path;
        var retained = false;
        for (final file in await _jobs(actorId, base)) {
          final job = Map<String, dynamic>.from(
            jsonDecode(await file.readAsString()) as Map,
          );
          if (_queueOwned(job)) {
            retained = true;
            continue;
          }
          await _dropFile(file, job, docs);
        }
        if (!retained && await dir.exists()) await dir.delete(recursive: true);
      } finally {
        _closedScopes.remove(dir.path);
      }
    }, allowClosed: true);
  }

  bool _standalone(
    Map<String, dynamic> job,
    File file,
    String docs,
    String actor,
    String base,
  ) {
    final kind = job['kind'] as String;
    final id = job['id'] as String;
    if (job['base'] != base ||
        job['actor'] != actor ||
        !const {'trail', 'waypoint', 'summit_log'}.contains(kind) ||
        p.basename(file.path) != '$kind-$id.json') {
      return false;
    }
    if (!_queueOwned(job)) return true;
    final account = currentAccountId?.call();
    if (account != null &&
        _files(job).any((entry) {
          final source = _queueSource(entry, docs);
          return source != null &&
              !p.isWithin(p.join(docs, 'unsynced', account), source);
        })) {
      return false;
    }
    return hasQueuedTarget?.call(PhotoTarget(kind, id), actor, base) == false;
  }

  bool _isDue(Map<String, dynamic> job) {
    final deadline = job['nextAttempt'];
    if (deadline == null) return true;
    final due = deadline is String ? DateTime.tryParse(deadline) : null;
    return due != null && !now().isBefore(due);
  }

  /// Does not repair, copy, migrate or rewrite a journal. The caller uses
  /// this before deciding whether the session needs a reachability probe.
  Future<({bool hasJournals, bool due})> scanStandalone(
    String actorId, {
    required String serverBaseUrl,
  }) async {
    final jobs = await _jobs(actorId, serverBaseUrl);
    if (jobs.isEmpty) return (hasJournals: false, due: false);
    final docs = (await documentsDirectory()).path;
    final due = jobs.any((file) {
      final job = _snapshot(file);
      return job != null &&
          _standalone(job, file, docs, actorId, serverBaseUrl) &&
          _pending(job) &&
          _isDue(job);
    });
    return (hasJournals: true, due: due);
  }

  Future<PhotoMutationResult> drain(
    String actorId, {
    String? serverBaseUrl,
    bool sweep = true,
    bool Function()? isCurrent,
  }) async {
    final base = serverBaseUrl ?? api.options.baseUrl;
    final epoch = sessionEpoch?.call();
    final account = currentAccountId?.call();
    bool current() =>
        api.options.baseUrl == base &&
        sessionEpoch?.call() == epoch &&
        currentAccountId?.call() == account &&
        isCurrent?.call() != false;
    final jobs = await _jobs(actorId, base);
    if (jobs.isEmpty || !current())
      return const PhotoMutationResult([], pending: false);
    var pending = false, progress = false;
    var rejected = 0;
    final completed = <String>[];
    for (final file in jobs) {
      if (!current()) break;
      final result = await _locked(file, () async {
        final docs = (await documentsDirectory()).path;
        if (!current()) return const PhotoMutationResult([], pending: false);
        final snapshot = _snapshot(file);
        if (snapshot == null ||
            !_standalone(snapshot, file, docs, actorId, base))
          return const PhotoMutationResult([], pending: false);
        if (!_isDue(snapshot))
          return const PhotoMutationResult([], pending: true);
        final job = await _read(file, docs);
        if (job == null) return const PhotoMutationResult([], pending: false);
        final queued = _queueOwned(job);
        if (!current() || !_standalone(job, file, docs, actorId, base))
          return const PhotoMutationResult([], pending: false);
        final result = await _flush(file, job, docs, isCurrent: current);
        if (queued && !result.pending && current())
          await _dropFile(file, job, docs);
        return result;
      });
      pending |= result.pending;
      progress |= result.madeProgress;
      rejected += result.rejectedCount;
      completed.addAll(result.completedPaths);
    }
    if (sweep && current()) {
      await sweepOrphanCopies(actorId, serverBaseUrl: base, isCurrent: current);
    }
    return PhotoMutationResult(
      [],
      pending: pending,
      madeProgress: progress,
      rejectedCount: rejected,
      completedPaths: completed,
    );
  }

  /// Reservations and receipts make every copy either live or reclaimable.
  Future<void> sweepOrphanCopies(
    String actorId, {
    String? serverBaseUrl,
    bool Function()? isCurrent,
  }) async {
    final base = serverBaseUrl ?? api.options.baseUrl;
    final epoch = sessionEpoch?.call();
    final account = currentAccountId?.call();
    final scope = (await _file(
      const PhotoTarget.trail('scope'),
      actorId,
      base,
    )).parent;
    bool current() =>
        api.options.baseUrl == base &&
        sessionEpoch?.call() == epoch &&
        currentAccountId?.call() == account &&
        isCurrent?.call() != false &&
        !_closedScopes.contains(scope.path);
    await _locked(File(p.join(scope.path, '.copies')), () async {
      if (!current() || !await scope.exists()) return;
      final docs = (await documentsDirectory()).path;
      if (!current() || !_exactScopeDirectory(scope)) return;
      final entries = scope.listSync(followLinks: false).whereType<File>();
      final jobs = entries.where((file) => file.path.endsWith('.json'));
      if (jobs.isEmpty) return;
      final reserved = <String>{};
      for (final file in jobs) {
        final job = _snapshot(file);
        // If a journal cannot be read, its copy reservations are unknown.
        if (job == null || job['base'] != base || job['actor'] != actorId)
          return;
        for (final entry in _files(job)) {
          if ((_waiting(entry) || entry['copying'] == true) &&
              entry['path'] is String) {
            try {
              reserved.add(resolvePhotoPath(docs, entry['path'] as String));
            } on ArgumentError {
              return;
            }
          }
        }
      }
      final managedCopy = RegExp(
        r'^(trail|waypoint|summit_log)-[A-Za-z0-9_-]+-\d+-.+$',
      );
      for (final entry in entries) {
        if (!current()) return;
        if (entry.path.endsWith('.json') ||
            entry.path.endsWith('.tmp') ||
            (!entry.path.endsWith('.part') &&
                !managedCopy.hasMatch(p.basename(entry.path))))
          continue;
        if (!reserved.contains(entry.path) &&
            !reserved.contains(
              entry.path.replaceFirst(RegExp(r'\.part$'), ''),
            )) {
          try {
            // No await between the live-scope/reservation check and deletion.
            entry.deleteSync();
          } on FileSystemException {
            // Best effort; a concurrent ack may already have removed it.
          }
        }
      }
    });
  }

  Future<PhotoMutationResult> _flush(
    File file,
    Map<String, dynamic> job,
    String docs, {
    bool initialProgress = false,
    int? previousRejections,
    bool retryImmediately = false,
    bool retryOwnedUploadsImmediately = false,
    bool Function()? isCurrent,
  }) async {
    final rejectionBaseline =
        previousRejections ?? (job['rejectedCount'] as int? ?? 0);
    var batchLimit = _files(job).length;
    final photos = (job['photos'] as List).cast<String>();
    var progress = initialProgress, transient = false, confirmedDeleted = false;

    String? pendingCoverPath() {
      if (job['coverPending'] != true) return null;
      final cover = job['cover'];
      for (final entry in _files(job)) {
        final key = entry['key'];
        final path = entry['path'];
        if (key is String &&
            path is String &&
            cover == 'pending:$key' &&
            _waiting(entry)) {
          return resolvePhotoPath(docs, path);
        }
      }
      return null;
    }

    PhotoMutationResult result({bool dropped = false}) => PhotoMutationResult(
      photos,
      pending: !dropped && _pending(job),
      madeProgress: progress,
      dropped: dropped,
      confirmedDeleted: confirmedDeleted,
      rejectedCount:
          (job['rejectedCount'] as int? ?? 0) -
          rejectionBaseline +
          (dropped ? _files(job).where(_waiting).length : 0),
      completedPaths: _files(job)
          .where((entry) => entry['source'] is String && !_waiting(entry))
          .map((entry) => resolvePhotoPath(docs, entry['source'] as String))
          .toList(),
      editorUploadReceipts: dropped
          ? const {}
          : _editorUploadReceipts(file, job, docs),
      coverPhoto: job['resolvedCover'] as String?,
      pendingCoverPath: dropped ? null : pendingCoverPath(),
      nextAttemptAt: job['nextAttempt'] is String
          ? DateTime.parse(job['nextAttempt'] as String)
          : null,
      pendingPaths: dropped
          ? []
          : _files(job)
                .where(_waiting)
                .map((entry) => resolvePhotoPath(docs, entry['path'] as String))
                .toList(),
    );
    if (!_pending(job)) return result();
    final due = job['nextAttempt'] as String?;
    final checkDeadline =
        !retryImmediately &&
        (!retryOwnedUploadsImmediately ||
            (job['removed'] as List).isNotEmpty ||
            job['coverPending'] == true);
    final beforeDeadline =
        checkDeadline && due != null && now().isBefore(DateTime.parse(due));
    if (beforeDeadline && !retryImmediately && !retryOwnedUploadsImmediately) {
      return result();
    }
    final preserveEditorSlot = beforeDeadline && retryOwnedUploadsImmediately;
    final base = job['base'] as String;
    final epoch = sessionEpoch?.call(),
        scopeEpoch = _scopeEpoch[file.parent.path] ?? 0;
    var authenticationLost = false;
    Object? sessionError;
    bool sessionCurrent() =>
        api.options.baseUrl == base &&
        sessionEpoch?.call() == epoch &&
        isCurrent?.call() != false &&
        canSend?.call(base, job['actor'] as String) != false;
    bool allowed() =>
        !authenticationLost &&
        !_closedScopes.contains(file.parent.path) &&
        (_scopeEpoch[file.parent.path] ?? 0) == scopeEpoch &&
        sessionCurrent();
    Future<PhotoMutationResult> finish() async {
      if (sessionError != null && sessionCurrent()) {
        await onSessionInvalid?.call(sessionError!);
      }
      return result();
    }

    if (!allowed()) return result();
    final target = PhotoTarget(job['kind'] as String, job['id'] as String);
    final client = AssetPhotoClient(api, baseUrl: base, canSend: allowed);
    Future<bool> failed(
      Object error, {
      Map<String, dynamic>? entry,
      bool uploadKeyConflict = false,
      String? removal,
      bool cover = false,
    }) async {
      if (_closedScopes.contains(file.parent.path)) {
        transient = true;
        return false;
      }
      bool apiStatus(Object error, List<int> statuses) =>
          error is DioException &&
          statuses.contains(error.response?.statusCode) &&
          error.response?.data is Map &&
          (error.response!.data as Map)['message'] is String;
      void sessionFailed(Object error) {
        authenticationLost = true;
        sessionError = error;
        transient = true;
      }

      // One API 401 fences every later request in this pass, even when a
      // subsequent private-target lookup would hide the record with a 404.
      if (apiStatus(error, [401])) sessionFailed(error);
      if (authenticationLost) return false;
      if (isApiMissingTarget(error) && allowed()) {
        final account = currentAccountId?.call();
        Object confirmation = error;
        try {
          await api.get(
            '$base/${target.kind == 'summit_log' ? 'summit-log' : target.kind}/${target.id}',
          );
          confirmation = StateError('Target still exists');
        } catch (lookupError) {
          confirmation = lookupError;
        }
        if (apiStatus(confirmation, [401])) sessionFailed(confirmation);
        if (!isApiMissingTarget(confirmation) ||
            !allowed() ||
            account == null) {
          transient = true;
          return false;
        }
        // A guest also gets a JSON 404 for an existing private target. Only
        // the same account's immediately adjacent lookup can prove deletion.
        try {
          final session = await api.get('$base/user/$account');
          if (!allowed() ||
              session.statusCode != 200 ||
              session.data is! Map ||
              (session.data as Map)['id'] != account) {
            transient = true;
            return false;
          }
        } catch (sessionFailure) {
          if (allowed() && apiStatus(sessionFailure, [401, 403, 404]))
            sessionFailed(sessionFailure);
          transient = true;
          return false;
        }
        confirmedDeleted =
            (confirmation as DioException).response?.statusCode == 404;
        progress = true;
        await _dropFile(file, job, docs);
        return true;
      }
      if (entry != null && (uploadKeyConflict || isPhotoFileRejection(error))) {
        entry['rejected'] = true;
        if (removal != null) (job['removed'] as List).remove(removal);
        if (cover) job['coverPending'] = false;
        job['rejectedCount'] = (job['rejectedCount'] as int? ?? 0) + 1;
        progress = true;
      } else {
        transient = true;
      }
      await _write(file, job);
      if (entry != null && entry['rejected'] == true)
        await _delete(entry['path'] as String?, docs);
      return false;
    }

    bool splitBatch(Object error) {
      if (error is! DioException ||
          ![400, 413, 415].contains(error.response?.statusCode))
        return false;
      final body = error.response?.data;
      final detail = body is Map ? body['detail'] : null;
      if (detail is Map &&
          detail['completedFileCount'] is int &&
          isPhotoFileRejection(error))
        return false;
      final form = error.requestOptions.data;
      if (form is! FormData || form.files.length < 2) return false;
      batchLimit = (form.files.length + 1) ~/ 2;
      return true;
    }

    // A pending filename-only removal can resolve against a newly reused
    // link after a lost DELETE reply. Keep the upload keyed, but don't
    // reintroduce an old filename while this job still owes that lookup.
    final reuseExactPhoto = (job['removed'] as List).cast<String>().every(
      (photo) => photoAssetId(photo) != null,
    );
    while (true) {
      final missing = _files(job).where(_waiting).take(batchLimit).toList();
      if (missing.isEmpty || transient) break;
      try {
        var acknowledged = 0;
        await client.upload(
          missing
              .map((entry) => resolvePhotoPath(docs, entry['path'] as String))
              .toList(),
          target,
          filenames: missing.map((entry) => entry['name'] as String).toList(),
          uploadKeys: missing
              .map((entry) => entry['uploadKey'] as String)
              .toList(),
          reuseExactPhoto: reuseExactPhoto,
          onProgress: (count, uploaded) async {
            for (var i = acknowledged; i < count; i++) {
              final photo = uploaded[i];
              missing[i]['photo'] = photo;
              if (!photos.contains(photo)) photos.add(photo);
              // This receipt confirms the target's link. Persist it without
              // a stale intent to unlink or hide that same asset again.
              final assetId = photoAssetId(photo);
              if (assetId == null) continue;
              bool sameAsset(Object? value) =>
                  value is String && photoAssetId(value) == assetId;
              (job['removed'] as List).removeWhere(sameAsset);
              if (job['deleted'] case final List deleted) {
                deleted.removeWhere(sameAsset);
              }
            }
            progress = true;
            job['photos'] = photos;
            await _write(file, job);
            for (final entry in missing.getRange(acknowledged, count))
              await _delete(entry['path'] as String?, docs);
            acknowledged = count;
          },
        );
      } catch (error) {
        if (splitBatch(error)) continue;
        final remaining = missing.where(_waiting).firstOrNull;
        var uploadKeyConflict = false;
        if (error is DioException &&
            error.response?.statusCode == 409 &&
            allowed()) {
          final body = error.response?.data;
          final form = error.requestOptions.data;
          if (body is Map &&
              body['code'] == 'upload_key_conflict' &&
              form is FormData &&
              remaining != null) {
            final keys = [
              for (final field in form.fields)
                if (field.key == 'uploadKeys') field.value,
            ];
            final position = keys.indexOf(remaining['uploadKey'] as String);
            if (position >= 0 && keys.length == form.files.length) {
              uploadKeyConflict =
                  keys.length == 1 ||
                  _conflictFollowsPrefix(body['detail'], position);
              if (!uploadKeyConflict) {
                // Isolate a conflict with an inconsistent receipt rather
                // than rejecting a guessed file. The keys stay unchanged.
                batchLimit = 1;
                continue;
              }
            }
          }
        }
        if (await failed(
          error,
          entry: remaining,
          uploadKeyConflict: uploadKeyConflict,
        ))
          return result(dropped: true);
        if (transient) break;
      }
    }
    if (preserveEditorSlot) {
      // Receipt progress is already durable. This early pass only admitted
      // owned uploads, so neither success nor failure can spend, reset or
      // postpone the shared slot still owed to the editor's remove/cover.
      return finish();
    }
    // Removal and cover failures do not depend on an upload having succeeded.
    for (final removal in List<String>.from(job['removed'] as List)) {
      try {
        final resolved = await _resolveAssetPhoto(
          job,
          target,
          removal,
          allowed,
        );
        if (resolved != null) await client.remove(resolved, target);
        (job['removed'] as List).remove(removal);
        photos.remove(removal);
        photos.remove(resolved);
        job['deleted'] = {
          ...(job['deleted'] as List? ?? const []),
          removal,
          if (resolved != null) resolved,
        }.toList();
        progress = true;
        await _write(file, job);
      } catch (error) {
        if (await failed(error, removal: removal)) return result(dropped: true);
      }
    }
    final requestedCover = job['cover'] as String?;
    if (job['coverPending'] == true &&
        requestedCover != null &&
        requestedCover.startsWith('pending:')) {
      final selectedFile = _files(job)
          .where((entry) => 'pending:${entry['key']}' == requestedCover)
          .firstOrNull;
      if (selectedFile == null ||
          selectedFile['rejected'] == true ||
          selectedFile['cancelled'] == true) {
        _cancelCover(job);
        progress = true;
      }
    }
    if (job['coverPending'] == true) {
      try {
        var cover = job['cover'] as String?;
        if (cover != null && cover.startsWith('pending:')) {
          final entry = _files(job)
              .where((entry) => 'pending:${entry['key']}' == cover)
              .firstOrNull;
          if (entry != null && _waiting(entry))
            throw StateError('Cover is awaiting its photo');
          cover = entry?['photo'] as String?;
        }
        final resolved = cover == null
            ? null
            : await _resolveAssetPhoto(job, target, cover, allowed);
        if (cover == null || resolved != null)
          await client.cover(target.id, resolved);
        job['resolvedCover'] = resolved;
        job['coverPending'] = false;
        progress = true;
        await _write(file, job);
      } catch (error) {
        if (await failed(error, cover: true)) return result(dropped: true);
      }
    }
    if (transient && _pending(job)) {
      final attempt = progress ? 1 : (job['attempts'] as int? ?? 0) + 1;
      const delays = [30, 120, 600, 1800];
      job['attempts'] = attempt;
      job['nextAttempt'] = now()
          .add(
            Duration(
              seconds: delays[(attempt - 1).clamp(0, delays.length - 1)],
            ),
          )
          .toIso8601String();
    } else if (progress || !_pending(job)) {
      job['attempts'] = 0;
      job.remove('nextAttempt');
    }
    if (!_closedScopes.contains(file.parent.path) && sessionCurrent()) {
      await _write(file, job);
    }
    // Persist the retry before ending the session and invalidating providers.
    return finish();
  }

  // Resolve pre-Asset filename intents by reading the current inventory.
  Future<String?> _resolveAssetPhoto(
    Map<String, dynamic> job,
    PhotoTarget target,
    String photo,
    bool Function() allowed,
  ) async {
    if (photoAssetId(photo) != null) return photo;
    if (!allowed()) throw StateError('Photo session changed');
    final relation = target.kind == 'trail'
        ? null
        : '${target.kind}_assets_via_${target.kind}.asset';
    late Response<dynamic> response;
    try {
      response = await api.get(
        '${job['base']}/${target.kind == 'summit_log' ? 'summit-log' : target.kind}/${target.id}',
        queryParameters: relation == null ? null : {'expand': relation},
      );
    } on DioException catch (error) {
      if ([401, 403, 404].contains(error.response?.statusCode)) rethrow;
      throw StateError('Photo lookup unavailable');
    }
    final current = ((response.data as Map)['photos'] as List).cast<String>();
    final match = current
        .where((url) => _basename(url) == _basename(photo))
        .firstOrNull;
    final photos = (job['photos'] as List).cast<String>()
      ..removeWhere((old) => photoAssetId(old) == null);
    final excluded = {
      ...(job['removed'] as List),
      ...(job['deleted'] as List? ?? const []),
    };
    photos.addAll(
      current.where(
        (url) =>
            !photos.contains(url) &&
            !excluded.any((old) => _basename(old as String) == _basename(url)),
      ),
    );
    job['photos'] = photos;
    if (match != null && photoAssetId(match) == null)
      throw StateError('Photo assets unavailable');
    return match;
  }
}

bool _conflictFollowsPrefix(Object? detail, int position) {
  if (detail == null) return position == 0;
  if (detail is! Map) return false;
  if (!(detail.containsKey('completedFileCount') ||
      detail.containsKey('uploadedAssets')))
    return position == 0;
  final count = detail['completedFileCount'];
  final assets = detail['uploadedAssets'];
  return count is int &&
      count == position &&
      assets is List &&
      assets.length == count;
}

bool isApiMissingTarget(Object error) {
  if (error is! DioException ||
      ![403, 404].contains(error.response?.statusCode))
    return false;
  final response = error.response!;
  return response.data is Map &&
      (response.data as Map)['message'] is String &&
      response.headers
              .value(Headers.contentTypeHeader)
              ?.contains('application/json') ==
          true;
}

bool isPhotoFileRejection(Object error) {
  if (error is! DioException) return false;
  final status = error.response?.statusCode;
  if (status == 413 || status == 415) return true;
  if (status != 400 || error.response?.data is! Map) return false;
  final body = error.response!.data as Map;
  final detail = body['detail'] is Map ? body['detail'] as Map : body;
  final data = detail['data'];
  return data is Map &&
      ['file', 'photos'].any((field) {
        final validation = data[field];
        return validation is Map &&
            [
              'validation_file_size_limit',
              'validation_invalid_mime_type',
            ].contains(validation['code']);
      });
}

/// A write can succeed before its response refresh fails. The server supplies
/// the committed ID so the caller can continue without creating a second row.
Future<Map<String, dynamic>> photoMetadataWrite(
  Future<Response<dynamic>> request,
  Map<String, dynamic> fallback,
) async {
  try {
    final response = await request;
    return Map<String, dynamic>.from(response.data as Map);
  } on DioException catch (error) {
    final body = error.response?.data;
    final detail = body is Map ? body['detail'] : null;
    final saved = detail is Map ? detail['savedRecord'] : null;
    if (detail is Map &&
        detail['recordCommitted'] == true &&
        saved is Map &&
        saved['id'] is String &&
        (saved['id'] as String).isNotEmpty) {
      return {
        ...Map<String, dynamic>.from(jsonDecode(jsonEncode(fallback)) as Map),
        ...Map<String, dynamic>.from(saved),
      };
    }
    rethrow;
  }
}

/// Pins metadata and its photo intent to the server/session selected at save.
class PhotoWriteSession {
  final Dio api;
  final String baseUrl;
  final int epoch;
  final int Function() currentEpoch;

  PhotoWriteSession(this.api, {required this.currentEpoch})
    : baseUrl = api.options.baseUrl,
      epoch = currentEpoch();

  void check() {
    if (api.options.baseUrl != baseUrl || currentEpoch() != epoch) {
      throw StateError('Server session changed during save');
    }
  }

  String route(String path) {
    check();
    return '$baseUrl$path';
  }
}
