import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/services/trail_download_service.dart';
import 'package:wanderer/store/local_trail_store.dart';

import 'support/offline_trail_fixture.dart';

const _localId = 'local-10-1';
const _stampedKey = 'local-11-1';
const _uncreatedKey = 'local-12-1';
const _actor = 'actor-$account';

TrailEntity _capture(OfflineTrailFixture h, TrailSyncState state) {
  final source = Directory(
    p.join(h.documents.path, 'unsynced', account, _localId),
  )..createSync(recursive: true);
  String pick(String name) =>
      (File(p.join(source.path, name))..writeAsBytesSync([8])).path;
  final row =
      TrailEntity.fromModel(
          trailModel(
            trailRow(id: _localId, name: 'Recorded hike'),
            gpx: originalGpx,
          ),
        )
        ..localId = _localId
        ..owner = account
        ..syncState = state
        ..syncAttempts = 2
        ..syncNextAttemptAt = DateTime.utc(2026, 2)
        ..navCacheJson = jsonEncode(navigation('Recorded directions'))
        ..localPhotos = [pick('trail-pick.jpg')];
  for (final key in [_stampedKey, _uncreatedKey]) {
    row.waypoints.add(
      WaypointEntity.fromModel(
        Waypoint.fromJson(waypointRow(id: '', name: 'Recorded $key'))
            .copyWith(localKey: key),
      )..localPhotos = [pick('$key.jpg')],
    );
  }
  h.store.box<TrailEntity>().put(row);
  writeServerTrailId(
    h.store,
    localId: _localId,
    serverId: trailId,
    serverPhotoFilenames: [first],
  );
  writeServerWaypointId(
    h.store,
    localId: _localId,
    waypointLocalKey: _stampedKey,
    serverWaypointId: waypointId,
    serverPhotoFilenames: [second],
  );
  final stored = h.stored;
  expect(stored.waypoints, hasLength(2));
  return stored;
}

Map<String, dynamic> _inventory() => trailRow(
  name: 'Server copy',
  photos: [first],
  gpx: true,
  waypoints: [
    waypointRow(photos: [second])..['author'] = _actor,
  ],
)..['author'] = _actor;

Future<TrailDownloadResult> _download(OfflineTrailFixture h) =>
    h.service.downloadTrail(trailModel(_inventory()), savedByUserId: account);

void _expectCapture(OfflineTrailFixture h, TrailEntity before) {
  final after = h.stored;
  expect(after.obxId, before.obxId);
  expect(after.owner, account);
  expect(after.localId, _localId);
  expect(after.syncState, before.syncState);
  expect(after.syncAttempts, before.syncAttempts);
  expect(after.syncNextAttemptAt, before.syncNextAttemptAt);
  expect(after.updated, before.updated);
  expect(after.name, 'Recorded hike');
  expect(after.gpxData, originalGpx);
  expect(after.navCacheJson, before.navCacheJson);
  expect(after.photos, before.photos);
  expect(after.localPhotos, before.localPhotos);
  expect(h.bytes(after.localPhotos.single), [8]);
  expect(
    after.waypoints.map((point) => point.id),
    unorderedEquals([waypointId, _uncreatedKey]),
  );
  for (final old in before.waypoints) {
    final point = after.waypoints.singleWhere((point) => point.id == old.id);
    expect(point.obxId, old.obxId);
    expect(point.trail.targetId, after.obxId);
    expect(point.localKey, old.localKey);
    expect(point.name, old.name);
    expect(point.photos, old.photos);
    expect(point.localPhotos, old.localPhotos);
    expect(h.bytes(point.localPhotos.single), [8]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final state in [TrailSyncState.pending, TrailSyncState.failed]) {
    test(
      'APP-PENDING-03 first owner Download preserves a stamped $state capture',
      () async {
        final h = OfflineTrailFixture();
        final before = _capture(h, state);
        final files = h.files;
        h.adapter
          ..inventory(_inventory())
          ..gpx(changedGpx)
          ..photo(first, [1])
          ..photo(second, [2]);

        final result = await _download(h);
        expect(result.isPartial, isTrue);
        expect(result.photosDeferred, 1);
        expect(result.photosUnavailable, 0);
        expect(h.adapter.requests.map((request) => request.uri.path), [
          trailPath,
          second,
        ]);
        expect(
          h.adapter.requests.first.queryParameters['photoInventory'],
          'required',
        );
        h.reopen();
        _expectCapture(h, before);
        expect(h.stored.savedByUserIds, [account]);
        final downloaded = h.stored.waypoints
            .singleWhere((point) => point.id == waypointId)
            .downloadedPhotos
            .single;
        expect(h.bytes(downloaded), [2]);
        expect(h.files, {...files, h.file(downloaded).path});

        h.adapter.requests.clear();
        await expectLater(
          h.service.refreshTrail(trailId, savedByUserId: account),
          throwsA(TrailDownloadFailure.pendingChanges),
        );
        expect(h.adapter.requests, isEmpty);
        if (state == TrailSyncState.pending) {
          expect(
            selectDrainCandidates(
              h.store,
              accountId: account,
              now: DateTime.utc(2026, 3),
            ).single.obxId,
            before.obxId,
          );
        }
        // A subsequent normal online read is not permission to rewrite a
        // queue row simply because it now also has library membership.
        applyServerTrailToLibraryRow(
          h.store,
          accountId: account,
          trail: trailModel(trailRow(name: 'Changed online'), gpx: changedGpx),
        );
        _expectCapture(h, before);
        expect(h.stored.savedByUserIds, [account]);
      },
    );
  }

  test(
    'a native markerless inventory cannot claim a pending capture',
    () async {
      final h = OfflineTrailFixture();
      final before = _capture(h, TrailSyncState.pending);
      final legacy =
          trailRow(
              photos: ['photo_ab123cd456.jpg'],
              gpx: true,
              waypoints: [waypointRow()..['collectionId'] = 'goeo2ubp103rzp9'],
            )
            ..['collectionId'] = 'e864strfxo14pm4'
            ..['author'] = _actor;
      h.adapter.inventory(legacy, marked: false);
      final files = h.files;

      await expectLater(
        _download(h),
        throwsA(TrailDownloadFailure.inventoryUnavailable),
      );
      expect(h.adapter.requests.single.uri.path, trailPath);
      expect(h.stored.savedByUserIds, isEmpty);
      expect(h.files, files);
      _expectCapture(h, before);
    },
  );

  test('a cached capture display cannot authorize first Download', () async {
    final h = OfflineTrailFixture();
    final before = _capture(h, TrailSyncState.pending);
    await expectLater(
      h.service.downloadTrail(before.toModel(), savedByUserId: account),
      throwsA(TrailDownloadFailure.needsServerTrail),
    );
    expect(h.adapter.requests, isEmpty);
    expect(h.stored.savedByUserIds, isEmpty);
    _expectCapture(h, before);
  });

  for (final state in [TrailSyncState.draft, TrailSyncState.uploading]) {
    test('first Download does not claim a stamped $state capture', () async {
      final h = OfflineTrailFixture();
      final before = _capture(h, state);

      await expectLater(
        _download(h),
        throwsA(TrailDownloadFailure.pendingChanges),
      );
      expect(h.adapter.requests, isEmpty);
      expect(h.stored.savedByUserIds, isEmpty);
      _expectCapture(h, before);
    });
  }

  test(
    'unknown server waypoint mapping cannot rewrite a pending capture',
    () async {
      final h = OfflineTrailFixture();
      final before = _capture(h, TrailSyncState.pending);
      h.adapter.inventory(trailRow(gpx: true)..['author'] = _actor);
      final files = h.files;

      await expectLater(_download(h), throwsA(TrailDownloadFailure.changed));
      expect(h.adapter.requests.single.uri.path, trailPath);
      expect(h.stored.savedByUserIds, isEmpty);
      expect(h.files, files);
      _expectCapture(h, before);
    },
  );

  test(
    'a concurrent receipt write prevents claiming the old pending snapshot',
    () async {
      final h = OfflineTrailFixture();
      final before = _capture(h, TrailSyncState.pending);
      h.adapter
        ..inventory(_inventory())
        ..photo(second, [2]);
      final response = h.adapter.handlers[trailPath]!;
      h.adapter.handlers[trailPath] = (options) {
        writeServerTrailId(
          h.store,
          localId: _localId,
          serverId: trailId,
          serverPhotoFilenames: [first, third],
        );
        return response(options);
      };
      final files = h.files;

      await expectLater(_download(h), throwsA(TrailDownloadFailure.changed));
      expect(h.stored.savedByUserIds, isEmpty);
      expect(h.files, files);
      before.photos = [first, third];
      _expectCapture(h, before);
    },
  );

  test('a failed waypoint binary cannot claim a capture or leave other staged copies', () async {
    final h = OfflineTrailFixture();
    final before = _capture(h, TrailSyncState.pending);
    h.adapter
      ..inventory(
        trailRow(
          waypoints: [
            waypointRow(photos: [second, third])..['author'] = _actor,
          ],
        )..['author'] = _actor,
      )
      ..photo(second, [2])
      ..photo(third, [0], status: 404);
    final files = h.files;

    await expectLater(
      _download(h),
      throwsA(TrailDownloadFailure.firstClaimPhotosUnavailable),
    );
    expect(
      h.adapter.requests.map((request) => request.uri.path),
      unorderedEquals([trailPath, second, third]),
    );
    expect(h.stored.savedByUserIds, isEmpty);
    expect(h.files, files);
    expect(
      h.stored.waypoints.every((point) => point.downloadedPhotos.isEmpty),
      isTrue,
    );
    _expectCapture(h, before);
  });
}
