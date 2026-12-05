import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/store/app_photo_paths.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/store/local_trail_store.dart';

import 'support/offline_trail_fixture.dart';

const _localId = 'local-10-1';
const _waypointKey = 'local-11-1';
const _localOnlyKey = 'local-12-1';
const _actor = 'actor-$account';

class _Api extends Api {
  _Api(this.client);
  final Dio client;
  @override
  Dio build() => client;
}

class _Documents extends PathProviderPlatform {
  _Documents(this.readPath);
  final Future<String?> Function() readPath;
  @override
  Future<String?> getApplicationDocumentsPath() => readPath();
}

TrailSync _sync(OfflineTrailFixture h) {
  final container = ProviderContainer(
    overrides: [
      objectBoxProvider.overrideWithValue(h.store),
      apiProvider.overrideWith(() => _Api(h.api)),
    ],
  );
  addTearDown(container.dispose);
  return container.read(trailSyncProvider.notifier);
}

File _write(String path, int byte) => File(path)
  ..parent.createSync(recursive: true)
  ..writeAsBytesSync([byte]);

String _pickPath(
  String documents,
  String name, {
  String owner = account,
  String localId = _localId,
  String key = _waypointKey,
}) => p.join(unsyncedWaypointPhotoDir(documents, owner, localId, key), name);

Map<String, dynamic> _listedPoint() =>
    waypointRow(photos: [first])..['author'] = _actor;

TrailEntity _seedStampedCapture(
  OfflineTrailFixture h, {
  required List<String> picks,
  List<String> localOnlyPicks = const [],
}) {
  final row = TrailEntity.fromModel(trailModel(trailRow()))
    ..owner = account
    ..localId = _localId
    ..syncState = TrailSyncState.pending;
  row.waypoints.add(
    WaypointEntity.fromModel(Waypoint.fromJson(_listedPoint()))
      ..localKey = _waypointKey
      ..localPhotos = picks,
  );
  if (localOnlyPicks.isNotEmpty) {
    row.waypoints.add(
      WaypointEntity.fromModel(
        Waypoint.fromJson(waypointRow(id: ''))
            .copyWith(localKey: _localOnlyKey),
      )..localPhotos = localOnlyPicks,
    );
  }
  h.store.box<TrailEntity>().put(row);
  return row;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'discard leaves a retained download with working photo bytes only',
    () async {
      final h = OfflineTrailFixture();
      final docs = h.documents.path;
      final portable = _write(_pickPath(docs, 'portable.jpg'), 1);
      final legacy = _write(_pickPath(docs, 'legacy.jpg'), 2);
      final localOnly = _write(
        _pickPath(docs, 'local.jpg', key: _localOnlyKey),
        3,
      );
      final missing = _pickPath(docs, 'already-missing.jpg');
      final captures = [
        storePhotoPath(docs, portable.path),
        legacy.path,
        storePhotoPath(docs, missing),
      ];
      final row = _seedStampedCapture(
        h,
        picks: captures,
        localOnlyPicks: [storePhotoPath(docs, localOnly.path)],
      );
      final listed = trailRow(waypoints: [_listedPoint()])..['author'] = _actor;
      h.adapter
        ..inventory(listed)
        ..photo(first, [7, 8, 9]);

      final download = await h.service.downloadTrail(
        trailModel(listed),
        savedByUserId: account,
      );
      expect(download.hasQueuedPicks, isTrue);
      final point = h.stored.waypoints.singleWhere((w) => w.id == waypointId);
      final copies = point.downloadedPhotos;
      expect(point.localPhotos, captures);
      expect(copies.map(h.bytes), [
        [7, 8, 9],
      ]);

      final sync = _sync(h);
      h.adapter.requests.clear();
      h.selectAccount(otherAccount);
      expect(await sync.deleteUnsynced(_localId), UnsyncedDeleteResult.failed);
      expect(h.adapter.requests, isEmpty);
      expect(h.stored.owner, account);
      expect(
        h.stored.waypoints.singleWhere((w) => w.id == waypointId).localPhotos,
        captures,
      );
      expect(portable.readAsBytesSync(), [1]);

      h.selectAccount(account);
      h.adapter.json(trailPath, {});
      expect(await sync.deleteUnsynced(_localId), UnsyncedDeleteResult.deleted);
      expect(h.adapter.requests.single.method, 'DELETE');
      expect(h.adapter.requests.single.uri.path, trailPath);
      expect(
        Directory(unsyncedTrailPhotoDir(docs, account, _localId)).existsSync(),
        isFalse,
      );

      h.reopen();
      final retained = h.stored;
      expect(retained.obxId, row.obxId);
      expect(retained.savedByUserIds, [account]);
      expect(retained.owner, isNull);
      expect(retained.localId, isNull);
      expect(retained.syncState, TrailSyncState.synced);
      expect(retained.waypoints, hasLength(2));
      expect(
        retained.waypoints
            .singleWhere((w) => w.id == waypointId)
            .downloadedPhotos,
        copies,
      );
      final displayed = retained.toModel().expand!.waypointsViaTrail!;
      for (final waypoint in displayed) {
        expect(waypoint.localPhotos, isEmpty, reason: waypoint.localKey);
      }
      expect(displayed.expand((w) => w.downloadedPhotos).map(h.bytes), [
        [7, 8, 9],
      ]);
    },
  );

  test(
    'discard clears an old absolute pick that still displays after relocation',
    () async {
      final h = OfflineTrailFixture();
      final oldDocs = Directory(
        p.join(h.root.resolveSymbolicLinksSync(), 'previous', 'Documents'),
      );
      final literal = _pickPath(oldDocs.path, 'moved.jpg');
      final oldPhoto = _write(literal, 5);
      final current = File(_pickPath(h.documents.path, 'moved.jpg'));
      current.parent.createSync(recursive: true);
      oldPhoto.renameSync(current.path);
      oldDocs.deleteSync(recursive: true);
      expect(oldDocs.existsSync(), isFalse);
      expect(File(literal).existsSync(), isFalse);

      _seedStampedCapture(h, picks: [literal]);
      final listed = trailRow(waypoints: [_listedPoint()])..['author'] = _actor;
      h.adapter
        ..inventory(listed)
        ..photo(first, [7, 8]);
      await h.seed(listed);
      final point = h.stored.waypoints.single;
      expect(point.localPhotos, [literal]);
      final displayed = point.toModel();
      expect(displayed.localPhotos, [current.path]);
      expect(displayed.localPhotos.map(h.bytes), [
        [5],
      ]);
      final copies = point.downloadedPhotos;
      expect(copies.map(h.bytes), [
        [7, 8],
      ]);

      h.adapter.json(trailPath, {});
      expect(
        await _sync(h).deleteUnsynced(_localId),
        UnsyncedDeleteResult.deleted,
      );
      expect(h.adapter.requests.single.method, 'DELETE');
      expect(current.existsSync(), isFalse);
      expect(oldDocs.existsSync(), isFalse);

      h.reopen();
      expect(h.stored.savedByUserIds, [account]);
      final retained = h.stored.waypoints.single;
      expect(retained.toModel().localPhotos, isEmpty);
      expect(retained.localPhotos, isEmpty);
      expect(retained.downloadedPhotos, copies);
      expect(retained.toModel().downloadedPhotos.map(h.bytes), [
        [7, 8],
      ]);
    },
    skip: Platform.isWindows ? 'Requires POSIX absence proof' : false,
  );

  test(
    'discard uses one root and leaves other scopes and symlinked refs alone',
    () async {
      final h = OfflineTrailFixture();
      final docs = h.documents.path;
      final owned = _write(_pickPath(docs, 'pick.jpg'), 1);
      final relative = storePhotoPath(docs, owned.path);
      final otherRoot = p.join(h.root.path, 'relocated', 'Documents');
      final otherFiles = [
        _write(_pickPath(docs, 'pick.jpg', owner: otherAccount), 2),
        _write(_pickPath(docs, 'pick.jpg', localId: 'local-10-11'), 3),
        _write(_pickPath(otherRoot, 'pick.jpg'), 4),
        _write(p.join(docs, 'library', trailId, 'old.jpg'), 5),
        _write(p.join(h.root.path, 'unrelated', 'pick.jpg'), 6),
      ];
      final viaDir = Link(p.join(owned.parent.path, 'linked-dir'))
        ..createSync(otherFiles.last.parent.path);
      final viaFile = Link(p.join(owned.parent.path, 'linked.jpg'))
        ..createSync(otherFiles.last.path);
      final literalRoot = h.root.resolveSymbolicLinksSync();
      final vanished = p.join(literalRoot, 'vanished', 'Documents');
      final oldRootLink = Link(p.join(literalRoot, 'old-root-link'))
        ..createSync(p.join(literalRoot, 'dangling-target'));
      final oldLeafLink = Link(
        _pickPath(
          p.join(literalRoot, 'old-leaf-link', 'Documents'),
          'pick.jpg',
        ),
      )..createSync(p.join(literalRoot, 'dangling-target'), recursive: true);
      final lookupError = p.join(literalRoot, 'x' * 4096);
      expect(
        FileSystemEntity.typeSync(lookupError, followLinks: false),
        FileSystemEntityType.notFound,
      );
      expect(
        () => Link(lookupError).targetSync(),
        throwsA(
          allOf(
            isA<FileSystemException>(),
            isNot(isA<PathNotFoundException>()),
          ),
        ),
      );
      final unverifiable = [
        _pickPath(p.join(oldRootLink.path, 'Documents'), 'pick.jpg'),
        oldLeafLink.path,
        _pickPath(p.join(lookupError, 'Documents'), 'pick.jpg'),
      ];
      for (final path in unverifiable) {
        expect(resolvePhotoPath(docs, path), owned.path);
      }
      final kept = [
        storePhotoPath(docs, otherFiles[0].path),
        otherFiles[1].path,
        otherFiles[2].path, // A real earlier Documents file is independent.
        storePhotoPath(docs, otherFiles[3].path),
        otherFiles[4].path,
        p.join(viaDir.path, 'pick.jpg'),
        storePhotoPath(docs, viaFile.path),
        ...unverifiable,
        _pickPath(vanished, 'linked.jpg'),
        _pickPath(vanished, 'pick.jpg', owner: otherAccount),
        _pickPath(vanished, 'pick.jpg', localId: 'local-10-11'),
        p.join(vanished, 'library', trailId, 'old.jpg'),
        '${p.dirname(_pickPath(vanished, 'pick.jpg'))}/./pick.jpg',
        '${owned.parent.path}/./pick.jpg',
        p.join('..', p.basename(docs), relative),
      ];
      final row = _seedStampedCapture(h, picks: [relative, ...kept])
        ..savedByUserIds = [otherAccount];
      h.store.box<TrailEntity>().put(row);
      h.adapter.handlers[trailPath] = (request) {
        expect(request.method, 'DELETE');
        PathProviderPlatform.instance = _Documents(() async => otherRoot);
        return ResponseBody.fromString('{}', 200);
      };

      expect(
        await _sync(h).deleteUnsynced(_localId),
        UnsyncedDeleteResult.deleted,
      );
      expect(h.stored.savedByUserIds, [otherAccount]);
      expect(h.stored.waypoints.single.localPhotos, kept);
      expect(owned.existsSync(), isFalse);
      expect(oldRootLink.existsSync(), isTrue);
      expect(oldLeafLink.existsSync(), isTrue);
      expect(otherFiles.map((f) => f.readAsBytesSync()), [
        [2],
        [3],
        [4],
        [5],
        [6],
      ]);
    },
    skip: Platform.isWindows ? 'Requires POSIX symlinks' : false,
  );

  test(
    'an aliased capture parent is not used to detach refs or clean files',
    () async {
      final h = OfflineTrailFixture();
      final docs = h.documents.path;
      final other = _write(_pickPath(docs, 'keep.jpg', owner: otherAccount), 1);
      final ownerDir = unsyncedAccountPhotoDir(docs, account);
      Link(ownerDir).createSync(unsyncedAccountPhotoDir(docs, otherAccount));
      final aliased = _pickPath(docs, 'keep.jpg');
      final row = _seedStampedCapture(h, picks: [aliased])
        ..savedByUserIds = [account];
      h.store.box<TrailEntity>().put(row);
      h.adapter.json(trailPath, {});

      expect(
        await _sync(h).deleteUnsynced(_localId),
        UnsyncedDeleteResult.deleted,
      );
      expect(other.existsSync(), isTrue);
      expect(other.readAsBytesSync(), [1]);
      expect(Link(ownerDir).existsSync(), isTrue);
      expect(h.stored.waypoints.single.localPhotos, [aliased]);
    },
    skip: Platform.isWindows ? 'Requires POSIX symlinks' : false,
  );

  test(
    'a draft promoted during path lookup is not discarded as a draft',
    () async {
      final h = OfflineTrailFixture();
      final pick = _write(_pickPath(h.documents.path, 'keep.jpg'), 1);
      final row = TrailEntity.fromModel(trailModel(trailRow(id: _localId)))
        ..owner = account
        ..localId = _localId
        ..syncState = TrailSyncState.draft;
      h.store.box<TrailEntity>().put(row);
      final documents = Completer<String?>();
      PathProviderPlatform.instance = _Documents(() => documents.future);
      final sync = _sync(h);
      final discard = sync.discardDraft(_localId);
      final promoted = promoteDraftToPending(
        h.store,
        _localId,
        accountId: account,
      );
      documents.complete(h.documents.path);
      expect(await discard, isFalse);
      expect(promoted, isTrue);
      expect(h.stored.syncState, TrailSyncState.pending);
      expect(pick.readAsBytesSync(), [1]);

      expect(await sync.deleteUnsynced(_localId), UnsyncedDeleteResult.deleted);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(pick.existsSync(), isFalse);
      expect(h.adapter.requests, isEmpty);
    },
  );
}
