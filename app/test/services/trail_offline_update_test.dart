import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/services/trail_download_service.dart';

import 'support/offline_trail_fixture.dart';

const _nativeTrailCollection = 'e864strfxo14pm4';
const _nativeWaypointCollection = 'goeo2ubp103rzp9';
const _nativePhoto = 'photo_ab123cd456.jpg';
const _changedNativePhoto = 'changed_ab123cd456.jpg';

Map<String, dynamic> _nativeTrail({
  String name = 'Legacy trail',
  List<String> photos = const [],
  List<Map<String, dynamic>> waypoints = const [],
}) =>
    trailRow(name: name, photos: photos, waypoints: waypoints)
      ..['collectionId'] = _nativeTrailCollection;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<TrailDownloadResult> update(
    OfflineTrailFixture h, {
    CancelToken? token,
    void Function(int, int)? progress,
  }) => h.service.refreshTrail(
    trailId,
    savedByUserId: account,
    cancelToken: token,
    onProgress: progress,
  );

  test(
    'authoritative empty lists remove only known unreferenced cache paths',
    () async {
      final h = OfflineTrailFixture();
      h.adapter
        ..photo(first, [1])
        ..photo(second, [2])
        ..photo(third, [3]);
      const removedWaypointId = 'waypoint0000002';
      await h.seed(
        trailRow(
          photos: [first, second],
          waypoints: [
            waypointRow(photos: [third]),
            waypointRow(id: removedWaypointId),
          ],
        ),
      );
      final before = h.stored;
      final keep = h.file(before.photos.first);
      final remove = h.file(before.photos.last);
      final oldWaypoint = before.waypoints.firstWhere(
        (w) => w.id == waypointId,
      );
      final waypointPhoto = h.file(h.waypointCopies(oldWaypoint).single);
      final unattached = File(
        p.join(remove.parent.path, 'aaaaaaaaaaaaaaaaaaaaaaaa.jpg'),
      )..writeAsBytesSync([9]);
      final picked = File(p.join(h.documents.path, 'unsynced', 'picked.jpg'))
        ..parent.createSync()
        ..writeAsBytesSync([8]);
      before.localPhotos = [before.photos.first];
      before.owner = otherAccount;
      before.localId = 'local-10-0';
      before.syncAttempts = 3;
      before.savedByUserIds.add(otherAccount);
      h.store.box<TrailEntity>().put(before);
      oldWaypoint.localPhotos.add(picked.path);
      h.store.box<WaypointEntity>().put(oldWaypoint);

      h.adapter.inventory(
        trailRow(
          name: 'Latest title',
          waypoints: [waypointRow(name: 'New waypoint title')],
        ),
      );
      final result = await update(h);

      h.reopen();
      final after = h.stored;
      expect(result.isPartial, isFalse);
      expect(after.obxId, before.obxId);
      expect(after.name, 'Latest title');
      expect(after.savedByUserIds, unorderedEquals([account, otherAccount]));
      expect(after.owner, before.owner);
      expect(after.localId, before.localId);
      expect(after.syncAttempts, 3);
      expect(after.photos, isEmpty);
      expect(after.localPhotos, before.localPhotos);
      expect(after.waypoints.single.obxId, oldWaypoint.obxId);
      expect(after.waypoints.single.name, 'New waypoint title');
      expect(after.waypoints.single.localPhotos, [picked.path]);
      expect(h.store.box<WaypointEntity>().getAll(), hasLength(1));
      expect(remove.existsSync(), isFalse);
      expect(waypointPhoto.existsSync(), isFalse);
      expect(keep.readAsBytesSync(), [1]); // Still referenced by localPhotos.
      expect(unattached.readAsBytesSync(), [9]);
      expect(picked.readAsBytesSync(), [8]);
      final request = h.adapter.requests.single;
      expect(request.uri.path, trailPath);
      expect(request.queryParameters['photoInventory'], 'required');
      expect(
        request.queryParameters['expand'],
        contains('waypoints_via_trail'),
      );
      expect(request.headers['Cache-Control'], contains('no-cache'));
    },
  );

  test('waypoint failure keeps only its own authorized copy; order and cover are stable', () async {
    final h = OfflineTrailFixture();
    h.adapter
      ..photo(first, [1])
      ..photo(second, [2])
      ..photo(third, [3]);
    await h.seed(
      trailRow(
        photos: [first, second],
        waypoints: [
          waypointRow(photos: [second, third]),
        ],
      ),
    );
    final before = h.stored;
    final cover = before.photos.last;
    final waypointCopy = h.waypointCopies(before.waypoints.single).first;
    h.file(waypointCopy).writeAsBytesSync([20]);

    h.adapter
      ..inventory(
        trailRow(
          name: 'Fresh',
          photos: [first, second],
          thumbnail: 1,
          waypoints: [
            waypointRow(photos: [third, second]),
            waypointRow(id: 'waypoint0000002', photos: [second]),
          ],
        ),
      )
      ..photo(first, [10])
      ..photo(second, [0], status: 503)
      ..photo(third, [30]);
    final result = await update(h);
    final after = h.stored;

    expect(result.isPartial, isTrue);
    expect(result.photosKept, 2);
    expect(result.photosUnavailable, 1);
    expect(after.name, 'Fresh');
    expect(after.photos.first, cover);
    expect(after.photos.map(h.bytes), [
      [2],
      [10],
    ]);
    final waypoints = {for (final item in after.waypoints) item.id: item};
    final point = waypoints[waypointId]!;
    expect(h.waypointCopies(point).last, waypointCopy);
    expect(h.waypointCopies(point).map(h.bytes), [
      [30],
      [20],
    ]);
    expect(h.waypointCopies(waypoints['waypoint0000002']!), isEmpty);
  });

  test(
    'strict web wire shape binds expanded links to the listed record',
    () async {
      final h = OfflineTrailFixture();
      const asset = 'asset0000000001';
      final row = trailRow(
        photos: [first],
        waypoints: [
          waypointRow(photos: [first]),
        ],
      );
      Map<String, dynamic> link(String field, String target) => {
        'id': 'link00000000001',
        field: target,
        'asset': asset,
        'expand': {
          'asset': {
            'id': asset,
            'type': 'photo',
            'storage_mode': 'link_private',
          },
        },
      };
      row['expand']['trail_assets_via_trail'] = [link('trail', trailId)];
      final spot =
          row['expand']['waypoints_via_trail'].single as Map<String, dynamic>;
      spot['expand'] = {
        'waypoint_assets_via_waypoint': [link('waypoint', waypointId)],
      };
      h.adapter.photo(first, [1]);
      await h.seed(row);
      h.adapter
        ..inventory(row)
        ..photo(first, [2]);
      expect((await update(h)).isPartial, isFalse);
      expect(h.bytes(h.stored.photos.single), [2]);
      expect(h.bytes(h.waypointCopies(h.stored.waypoints.single).single), [2]);
    },
  );

  test(
    'stable asset identity survives changed URL and historical URL-hash names',
    () async {
      final h = OfflineTrailFixture();
      h.adapter.photo(first, [1]);
      await h.seed(trailRow(photos: [first]));
      final before = h.stored;
      final current = h.file(before.photos.single);
      final oldHash = sha256
          .convert(utf8.encode('$server$first'))
          .toString()
          .substring(0, 24);
      final older = current.renameSync(p.join(current.parent.path, oldHash));
      before.photos = [older.path];
      h.store.box<TrailEntity>().put(before);
      const newPath =
          '/api/v1/files/assetcollect001/asset0000000001/renamed.jpg';
      const newerPath =
          '/api/v1/files/assetcollect001/asset0000000001/another.jpg';

      h.adapter
        ..inventory(trailRow(photos: ['$newPath?share=x']))
        ..photo(newPath, [0], status: 503);
      expect((await update(h)).photosKept, 1);
      expect(h.file(h.stored.photos.single).path, older.path);
      expect(older.readAsBytesSync(), [1]);

      h.adapter.photo(newPath, [2]);
      expect((await update(h)).isPartial, isFalse);
      final stable = h.stored.photos.single;
      h.adapter
        ..inventory(trailRow(photos: ['$newerPath?share=y']))
        ..photo(newerPath, [0], status: 503);
      expect((await update(h)).photosKept, 1);
      expect(h.stored.photos, [stable]);
      expect(h.bytes(stable), [2]);
    },
  );

  test(
    'missing copies, invalid URLs and unrelated on-disk files are not reused',
    () async {
      final h = OfflineTrailFixture();
      h.adapter
        ..photo(first, [1])
        ..photo(second, [2]);
      await h.seed(trailRow(photos: [first, second]));
      final before = h.stored;
      h.file(before.photos.first).deleteSync();
      final orphan = h.file(before.photos.last);
      before.photos = [
        before.photos.first,
      ]; // Second download is no longer referenced.
      h.store.box<TrailEntity>().put(before);
      h.adapter
        ..inventory(
          trailRow(photos: [first, second, 'file:///tmp/no.jpg', third]),
        )
        ..photo(first, [0], status: 503)
        ..photo(second, [0], status: 503)
        ..photo(third, [3]);

      final result = await update(h);
      expect(result.photosKept, 0);
      expect(result.photosUnavailable, 3);
      expect(h.stored.photos.map(h.bytes), [
        [3],
      ]);
      expect(orphan.readAsBytesSync(), [2]);
      expect(h.adapter.requests.map((r) => r.uri.scheme).toSet(), {'https'});
    },
  );

  final incomplete = <String, void Function(OfflineTrailServer)>{
    'offline': (api) => api.offline = true,
    'strict 503': (api) => api.json(trailPath, {
      'message': 'asset_inventory_unavailable',
    }, status: 503),
    'unmarked all-empty raw fields': (api) =>
        api.inventory(_nativeTrail(), marked: false),
    'unrecognized unmarked server with filenames': (api) =>
        api.inventory(trailRow(photos: [_nativePhoto]), marked: false),
    'unmarked asset URLs': (api) =>
        api.inventory(trailRow(photos: [first]), marked: false),
    'unknown waypoint relation': (api) =>
        api.inventory(trailRow()..remove('expand')),
    'missing waypoint photos': (api) =>
        api.inventory(trailRow(waypoints: [waypointRow()..remove('photos')])),
    'wrong trail id': (api) => api.inventory(trailRow(id: 'not-this-trail')),
    'wrong waypoint parent': (api) => api.inventory(
      trailRow(waypoints: [waypointRow(parent: 'not-this-trail')]),
    ),
    'duplicate waypoints': (api) =>
        api.inventory(trailRow(waypoints: [waypointRow(), waypointRow()])),
    'paginated relation wrapper': (api) => api.inventory(
      trailRow()
        ..['expand'] = {
          'waypoints_via_trail': {'items': [], 'totalPages': 2},
        },
    ),
    'stale inventory response': (api) => api.json(
      trailPath,
      trailRow(),
      headers: {
        'X-Wanderer-Photo-Inventory': ['complete'],
        'Age': ['100'],
      },
    ),
    'contradictory empty photo projection': (api) {
      final row = trailRow();
      row['expand']['trail_assets_via_trail'] = [
        {'trail': trailId, 'asset': 'asset0000000001'},
      ];
      api.inventory(row);
    },
    'photo projection names a different asset than its link': (api) {
      final row = trailRow(photos: [second]);
      row['expand']['trail_assets_via_trail'] = [
        {
          'trail': trailId,
          'asset': 'asset0000000001',
          'expand': {
            'asset': {'id': 'asset0000000001'},
          },
        },
      ];
      api.inventory(row);
    },
    'markerless legacy expansion omitting a cached waypoint': (api) =>
        api.inventory(_nativeTrail(photos: [_nativePhoto]), marked: false),
    'markerless saturated native expansion': (api) => api.inventory(
      _nativeTrail(
        photos: [_nativePhoto],
        waypoints: [
          for (var i = 0; i < 1000; i++)
            waypointRow(id: 'waypoint$i')
              ..['collectionId'] = _nativeWaypointCollection,
        ],
      ),
      marked: false,
    ),
  };

  for (final entry in incomplete.entries) {
    test('${entry.key} aborts before changing media or navigation', () async {
      final h = OfflineTrailFixture();
      h.adapter
        ..photo(first, [1])
        ..photo(second, [2]);
      await h.seed(
        trailRow(
          photos: [first],
          gpx: true,
          waypoints: [
            waypointRow(photos: [second]),
          ],
        ),
        gpx: originalGpx,
      );
      final before = h.stored;
      final files = h.files;
      entry.value(h.adapter);

      await expectLater(
        update(h),
        throwsA(TrailDownloadFailure.inventoryUnavailable),
      );
      final after = h.stored;
      expect(after.photos, before.photos);
      expect(
        h.waypointCopies(after.waypoints.single),
        h.waypointCopies(before.waypoints.single),
      );
      expect(h.bytes(after.photos.single), [1]);
      expect(h.bytes(h.waypointCopies(after.waypoints.single).single), [2]);
      expect(after.navCacheJson, before.navCacheJson);
      expect(after.gpxData, before.gpxData);
      expect(h.files, files);
      expect(h.adapter.requests.single.uri.path, trailPath);
    });
  }

  test(
    'proven legacy inline lists update an existing download without a marker',
    () async {
      final h = OfflineTrailFixture();
      const original =
          '/api/v1/files/$_nativeTrailCollection/$trailId/$_nativePhoto';
      const changed =
          '/api/v1/files/$_nativeTrailCollection/$trailId/$_changedNativePhoto';
      final waypoints = [
        waypointRow()..['collectionId'] = _nativeWaypointCollection,
      ];
      h.adapter
        ..photo(original, [1])
        ..photo(changed, [2]);
      await h.seed(_nativeTrail(photos: [_nativePhoto], waypoints: waypoints));
      final old = h.file(h.stored.photos.single);
      h.adapter.inventory(
        _nativeTrail(
          name: 'Legacy update',
          photos: [_changedNativePhoto],
          waypoints: waypoints,
        ),
        marked: false,
      );

      expect((await update(h)).isPartial, isFalse);
      expect(h.stored.name, 'Legacy update');
      expect(h.bytes(h.stored.photos.single), [2]);
      expect(old.existsSync(), isFalse);
      expect(h.adapter.requests.map((r) => r.uri.path), [trailPath, changed]);
    },
  );

  test(
    'even a different account needs fresh proof to download over a shared row',
    () async {
      final h = OfflineTrailFixture();
      h.adapter.photo(first, [1]);
      final row = trailRow(photos: [first]);
      await h.seed(row);
      final before = h.stored;
      h.selectAccount(otherAccount);

      await expectLater(update(h), throwsA(TrailDownloadFailure.changed));
      expect(h.adapter.requests, isEmpty);
      h.adapter.inventory(trailRow(), marked: false);
      await expectLater(
        h.service.downloadTrail(trailModel(row), savedByUserId: otherAccount),
        throwsA(TrailDownloadFailure.inventoryUnavailable),
      );
      expect(h.stored.savedByUserIds, [account]);
      expect(h.stored.photos, before.photos);
      expect(h.bytes(before.photos.single), [1]);

      h.adapter
        ..inventory(row)
        ..photo(first, [2]);
      await h.service.downloadTrail(
        trailModel(row),
        savedByUserId: otherAccount,
      );
      expect(h.stored.savedByUserIds, unorderedEquals([account, otherAccount]));
      expect(h.stored.obxId, before.obxId);
      expect(h.bytes(h.stored.photos.single), [2]);
    },
  );

  test(
    'a shared live capture keeps its pending picks and uncreated waypoints',
    () async {
      final h = OfflineTrailFixture();
      h.adapter.photo(first, [1]);
      final online = trailRow(
        photos: [first],
        waypoints: [
          waypointRow(photos: [first]),
        ],
      );
      await h.seed(online);
      final row = h.stored
        ..owner = account
        ..localId = 'local-10-0'
        ..syncState = TrailSyncState.pending;
      final pending = File(p.join(h.documents.path, 'unsynced', 'picked.jpg'))
        ..parent.createSync()
        ..writeAsBytesSync([8]);
      final local = WaypointEntity(
        id: 'local-20-0',
        created: DateTime.utc(2026),
        updated: DateTime.utc(2026),
        author: 'actor',
        lat: 47,
        lon: 8,
        localKey: 'local-20-0',
        localPhotos: [pending.path],
      );
      row.waypoints.add(local);
      h.store.box<TrailEntity>().put(row);
      h.adapter.inventory(trailRow());
      final before = h.stored;
      h.selectAccount(otherAccount);
      await expectLater(
        h.service.downloadTrail(
          trailModel(online),
          savedByUserId: otherAccount,
        ),
        throwsA(TrailDownloadFailure.pendingChanges),
      );
      expect(h.adapter.requests, isEmpty);
      final after = h.stored;
      expect(after.photos, before.photos);
      expect(h.bytes(after.photos.single), [1]);
      expect(
        after.waypoints.map((waypoint) => waypoint.id),
        unorderedEquals([waypointId, local.id]),
      );
      expect(
        after.waypoints
            .firstWhere((waypoint) => waypoint.id == local.id)
            .localPhotos,
        [pending.path],
      );
      expect(pending.readAsBytesSync(), [8]);
      expect(after.savedByUserIds, [account]);
    },
  );

  for (final fail in ['empty navigation', 'missing gpx', 'unavailable gpx']) {
    test(
      '$fail does not publish a changed geometry with old navigation',
      () async {
        final h = OfflineTrailFixture();
        h.adapter.photo(first, [1]);
        await h.seed(trailRow(photos: [first], gpx: true), gpx: originalGpx);
        final before = h.stored;
        final files = h.files;
        h.adapter
          ..inventory(
            trailRow(
              name: 'Changed',
              photos: [first],
              gpx: fail != 'missing gpx',
            ),
          )
          ..gpx(changedGpx, status: fail == 'unavailable gpx' ? 503 : 200)
          ..json(navPath, {'shape': [], 'maneuvers': []})
          ..photo(first, [2]);

        await expectLater(
          update(h),
          throwsA(TrailDownloadFailure.routeUnavailable),
        );
        final after = h.stored;
        expect(after.name, before.name);
        expect(after.gpxData, originalGpx);
        expect(after.navCacheJson, before.navCacheJson);
        expect(after.photos, before.photos);
        expect(h.bytes(after.photos.single), [1]);
        expect(h.files, files);
        expect(h.adapter.requests.where((r) => r.uri.path == first), isEmpty);
      },
    );
  }

  test('equivalent geometry can retain directions; successful new nav replaces the matched pair', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    final row = trailRow(photos: [first], gpx: true);
    await h.seed(row, gpx: originalGpx);
    final nav = h.stored.navCacheJson;
    final equivalent = originalGpx.replaceFirst(
      '<trk>',
      '<trk><name>Renamed</name>',
    );
    h.adapter
      ..inventory(row)
      ..gpx(equivalent)
      ..json(navPath, {'shape': [], 'maneuvers': []})
      ..photo(first, [2]);
    expect((await update(h)).navigation, OfflineNavigationWarning.kept);
    expect(h.stored.gpxData, equivalent);
    expect(h.stored.navCacheJson, nav);
    expect(h.bytes(h.stored.photos.single), [2]);

    h.adapter
      ..gpx(changedGpx)
      ..json(navPath, navigation('New directions', changed: true))
      ..photo(first, [3]);
    expect((await update(h)).isPartial, isFalse);
    expect(h.stored.gpxData, changedGpx);
    expect(h.stored.navCacheJson, contains('New directions'));
    expect(h.bytes(h.stored.photos.single), [3]);
    expect(
      h.adapter.requests
          .lastWhere((r) => r.uri.path == navPath)
          .data['shape']
          .last,
      {'lat': 48.0, 'lon': 9.0},
    );
  });

  for (final fault in [
    'cancellation',
    'temporary storage error',
    'switched account',
    'concurrent write',
  ]) {
    test(
      '$fault after a staged photo leaves no partial DB or file update',
      () async {
        final h = OfflineTrailFixture();
        h.adapter.photo(first, [1]);
        await h.seed(trailRow(photos: [first]));
        final before = h.stored;
        final files = h.files;
        final gate = Completer<void>();
        final token = CancelToken();
        h.adapter
          ..inventory(trailRow(photos: [first, second]))
          ..photo(first, [2])
          ..handlers[second] = (_) async {
            await gate.future;
            if (fault == 'temporary storage error')
              throw FileSystemException('Disk full');
            return ResponseBody.fromBytes(
              [3],
              200,
              headers: {
                Headers.contentLengthHeader: ['1'],
              },
            );
          };
        final result = await errorFrom(
          update(
            h,
            token: token,
            progress: (_, _) {
              if (gate.isCompleted ||
                  !h.files
                      .difference(files)
                      .any((path) => !path.endsWith('.part'))) {
                return;
              }
              switch (fault) {
                case 'cancellation':
                  token.cancel();
                case 'switched account':
                  h.selectAccount(otherAccount);
                case 'concurrent write':
                  final newer = h.stored
                    ..name = 'Another operation'
                    ..updated = DateTime.utc(2026, 2);
                  h.store.box<TrailEntity>().put(newer);
              }
              gate.complete();
            },
          ),
        );

        expect(
          gate.isCompleted,
          isTrue,
          reason: 'Fault must occur after a staged file exists',
        );
        expect(result, switch (fault) {
          'cancellation' => isA<DioException>().having(
            CancelToken.isCancel,
            'cancelled',
            true,
          ),
          'temporary storage error' => TrailDownloadFailure.storage,
          _ => TrailDownloadFailure.changed,
        });
        expect(
          h.stored.name,
          fault == 'concurrent write' ? 'Another operation' : before.name,
        );
        expect(h.stored.photos, before.photos);
        expect(h.stored.navCacheJson, before.navCacheJson);
        expect(h.bytes(before.photos.single), [1]);
        expect(h.files, files);
      },
    );
  }
}
