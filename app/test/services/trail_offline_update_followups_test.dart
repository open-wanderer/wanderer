import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/services/trail_download_service.dart';
import 'package:wanderer/store/local_trail_store.dart';

import 'support/offline_trail_fixture.dart';

const _fourth = '/api/v1/assets/asset0000000004/file';
const _routeOnly =
    '<gpx><rte><rtept lat="37.4" lon="-80"/>'
    '<rtept lat="37.41" lon="-80.01"/></rte></gpx>';
const _waypointAuthor = 'actor0000000001';

File _legacyFile(OfflineTrailFixture h, String spot, String basename) {
  return File(
    p.join(
      h.documents.path,
      'library',
      trailId,
      'waypoints',
      spot,
      'photos',
      basename,
    ),
  );
}

WaypointEntity _legacyWaypoint(
  OfflineTrailFixture h,
  TrailEntity parent,
  Map<String, dynamic> row,
  List<String> paths,
) {
  final point = WaypointEntity.fromModel(Waypoint.fromJson(row))
    ..localPhotos = paths;
  point.trail.targetId = parent.obxId;
  h.store.box<WaypointEntity>().put(point);
  return point;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<TrailDownloadResult> update(OfflineTrailFixture h) =>
      h.service.refreshTrail(trailId, savedByUserId: account);

  test(
    'OFF-LEAK-01 successive partial retries replace only proven managed files',
    () async {
      final h = OfflineTrailFixture();
      h.adapter
        ..photo(first, [1])
        ..photo(second, [2])
        ..photo(third, [3])
        ..photo(_fourth, [4]);
      await h.seed(trailRow(photos: [first, second, third, _fourth]));
      final kept = h.stored.photos.first;
      final keptThird = h.stored.photos[2];
      final retired = h.file(h.stored.photos.last);
      final unrelated = File(p.join(retired.parent.path, 'unreferenced.jpg'))
        ..writeAsBytesSync([7]);
      h.adapter
        ..inventory(trailRow(photos: [first, second, third]))
        ..photo(first, [0], status: 404)
        ..photo(third, [0], status: 503);

      for (var i = 5; i < 9; i++) {
        final replaced = h.file(h.stored.photos[1]);
        h.adapter.photo(second, [i]);
        final result = await update(h);
        expect(result.isPartial, isTrue);
        expect(result.photosKept, 2);
        expect(result.photosUnavailable, 0);
        final after = h.stored.photos;
        expect(after.first, kept);
        expect(after.last, keptThird);
        expect(after.map(h.bytes), [
          [1],
          [i],
          [3],
        ]);
        expect(replaced.existsSync(), isFalse);
        expect(retired.existsSync(), isFalse);
        expect(h.files, {
          ...after.map((path) => h.file(path).path),
          unrelated.path,
        });
        expect(unrelated.readAsBytesSync(), [7]);
      }
    },
  );

  test(
    'OFF-LEAK-01 same-key retries prune old slots while another photo is missing',
    () async {
      final h = OfflineTrailFixture();
      h.adapter.photo(first, [1]);
      await h.seed(trailRow(photos: [first]));
      h.adapter.inventory(trailRow(photos: [first, second]));

      for (final (index, status) in [503, 404, 503, 404].indexed) {
        final replaced = h.file(h.stored.photos.single);
        final fresh = [index + 2];
        h.adapter
          ..photo(first, fresh)
          ..photo(second, [0], status: status);

        final result = await update(h);
        expect(result.isPartial, isTrue);
        expect(result.photosKept, 0);
        expect(result.photosUnavailable, 1);
        final current = h.stored.photos.single;
        expect(h.bytes(current), fresh);
        expect(replaced.existsSync(), isFalse);
        expect(h.files, {h.file(current).path});
      }
    },
  );

  for (final oldName in [
    '1234567890abcdefabcdefab.jpg',
    'legacy_photo_ab123cd456.jpg',
  ]) {
    test(
      'an ambiguous old route reference ($oldName) survives a partial abort',
      () async {
        final h = OfflineTrailFixture();
        h.adapter
          ..photo(first, [1])
          ..photo(second, [2]);
        await h.seed(trailRow(photos: [first, second]));
        final before = h.stored;
        final old = h.file(before.photos.first);
        final historic = old.renameSync(p.join(old.parent.path, oldName));
        before.photos = [historic.path, before.photos.last];
        h.store.box<TrailEntity>().put(before);
        final originalFiles = h.files;
        h.adapter
          ..inventory(trailRow(name: 'Not published', photos: [first, second]))
          ..photo(first, [0], status: 503)
          ..photo(second, [8]);

        final error = await errorFrom(update(h));
        expect(h.stored.photos, before.photos);
        expect(h.stored.photos.map(h.bytes), [
          [1],
          [2],
        ]);
        expect(h.files, originalFiles);
        expect(h.stored.name, before.name);
        expect(error.toString(), contains('photoCopiesUncertain'));
      },
    );
  }

  test('APP-V2-LEAK-R2 retires a URL-hash alias only when a different copy was saved', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    await h.seed(trailRow(photos: [first]));
    final before = h.stored;
    final file = h.file(before.photos.single);
    final hash = sha256
        .convert(utf8.encode('$server$first'))
        .toString()
        .substring(0, 24);
    final previous = file.renameSync(p.join(file.parent.path, hash));
    final unrelated = File(p.join(file.parent.path, 'unreferenced.jpg'))
      ..writeAsBytesSync([9]);
    before.photos = [previous.path];
    h.store.box<TrailEntity>().put(before);
    h.adapter
      ..inventory(trailRow(photos: [first, second]))
      ..photo(first, [0], status: 503)
      ..photo(second, [0], status: 404);

    expect((await update(h)).photosKept, 1);
    expect(h.file(h.stored.photos.single).path, previous.path);
    expect(previous.readAsBytesSync(), [1]);

    h.adapter.photo(first, [3]);
    expect((await update(h)).photosUnavailable, 1);
    expect(h.bytes(h.stored.photos.single), [3]);
    expect(previous.existsSync(), isFalse);
    expect(unrelated.readAsBytesSync(), [9]);
  });

  test('APP-V2-LEAK-R2 retires a proven bare filename during a partial waypoint refresh', () async {
    final h = OfflineTrailFixture();
    await h.seed(trailRow());
    const filename = 'legacy_ab123cd456.jpg';
    final photo = _legacyFile(h, waypointId, filename)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([1]);
    final row = waypointRow(photos: [filename]);
    _legacyWaypoint(h, h.stored, row, [photo.path]);
    h.adapter
      ..inventory(
        trailRow(
          waypoints: [
            waypointRow(photos: [filename, second]),
          ],
        ),
      )
      ..photo('/api/v1/files/waypoints/$waypointId/$filename', [2])
      ..photo(second, [0], status: 503);

    expect((await update(h)).photosUnavailable, 1);
    expect(h.bytes(h.waypointCopies(h.stored.waypoints.single).single), [2]);
    expect(photo.existsSync(), isFalse);
  });

  test('OFF-WP-03 same-directory legacy downloads differ from identically named queued picks', () async {
    final h = OfflineTrailFixture();
    await h.seed(trailRow());
    const filename = 'legacy_ab123cd456.jpg';
    const deletedId = 'waypoint0000002';
    final download = _legacyFile(h, waypointId, filename)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([1]);
    final deleted = _legacyFile(h, deletedId, filename)
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([2]);
    final queued =
        File(
            p.join(
              h.documents.path,
              'unsynced',
              account,
              'local-1-1',
              filename,
            ),
          )
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync([8]);
    final ambiguous = File(p.join(download.parent.path, 'unattested.jpg'))
      ..writeAsBytesSync([9]);
    final point = waypointRow(photos: [filename]);
    _legacyWaypoint(h, h.stored, point, [
      download.path,
      queued.path,
      ambiguous.path,
    ]);
    _legacyWaypoint(
      h,
      h.stored,
      waypointRow(id: deletedId, photos: [filename]),
      [deleted.path],
    );
    const address = '/api/v1/files/waypoints/$waypointId/$filename';
    h.adapter
      ..inventory(trailRow(waypoints: [point]))
      ..photo(address, [0], status: 503);

    expect((await update(h)).photosKept, 1);
    expect(h.stored.waypoints.single.id, waypointId);
    expect(deleted.existsSync(), isFalse);
    expect(download.readAsBytesSync(), [1]);
    h.adapter.photo(address, [3]);
    expect((await update(h)).isPartial, isFalse);
    expect(download.existsSync(), isFalse);
    final after = h.stored.waypoints.single;
    final references = {...after.localPhotos, ...h.waypointCopies(after)};
    expect(
      references.map(h.bytes),
      unorderedEquals([
        [3],
        [8],
        [9],
      ]),
    );
    expect(queued.readAsBytesSync(), [8]);
    expect(ambiguous.readAsBytesSync(), [9]);
  });

  test(
    'a legacy waypoint filename from a moved root is not classified or pruned',
    () async {
      final h = OfflineTrailFixture();
      await h.seed(trailRow());
      const filename = 'legacy_ab123cd456.jpg';
      final old =
          File(
              p.join(
                h.root.path,
                'Documents',
                'library',
                trailId,
                'waypoints',
                waypointId,
                'photos',
                filename,
              ),
            )
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync([1]);
      final current = _legacyFile(h, waypointId, filename)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([2]);
      final point = waypointRow(photos: [filename]);
      _legacyWaypoint(h, h.stored, point, [old.path]);
      h.adapter.inventory(trailRow(waypoints: [waypointRow()]));

      await update(h);
      expect(h.stored.waypoints.single.localPhotos, [old.path]);
      expect(old.readAsBytesSync(), [1]);
      expect(current.readAsBytesSync(), [2]);
    },
  );

  test(
    'APP-V2-ORPHAN-R1 adopts the dangling row without a broken cache entry',
    () async {
      final h = OfflineTrailFixture();
      await h.seed(trailRow());
      final parent = h.stored;
      final point = waypointRow(photos: [first])..['author'] = _waypointAuthor;
      final path = _legacyFile(h, waypointId, 'no-longer-present.jpg').path;
      final orphan = _legacyWaypoint(h, parent, point, [path]);
      orphan.downloadedPhotos = [
        p.relative(
          _legacyFile(h, waypointId, 'gone-managed.jpg').path,
          from: h.documents.path,
        ),
      ];
      h.store.box<WaypointEntity>().put(orphan);
      h.store.box<TrailEntity>().remove(
        parent.obxId,
      ); // Older Remove Download behavior.
      final detached = h.store.box<WaypointEntity>().get(orphan.obxId)!;
      expect(detached.trail.target, isNull);
      final row = trailRow(waypoints: [point]);
      h.adapter
        ..inventory(row)
        ..photo(first, [3]);

      await h.service.downloadTrail(trailModel(row), savedByUserId: account);
      h.reopen();
      final after = h.stored.waypoints.single;
      expect(after.obxId, orphan.obxId);
      expect(after.trail.targetId, h.stored.obxId);
      final references = {...after.localPhotos, ...h.waypointCopies(after)};
      expect(references, hasLength(1));
      final fresh = h.file(references.single);
      expect(fresh.path, isNot(path));
      expect(fresh.readAsBytesSync(), [3]);
      expect(
        h.adapter.requests.first.queryParameters['photoInventory'],
        'required',
      );

      h.adapter.inventory(trailRow());
      await update(h);
      h.reopen();
      expect(h.stored.waypoints, isEmpty);
      expect(h.store.box<WaypointEntity>().get(orphan.obxId), isNull);
      expect(fresh.existsSync(), isFalse);
    },
  );

  test('an unlinked waypoint carries proven picks and new bytes, not dangling cache refs', () async {
    final h = OfflineTrailFixture();
    await h.seed(trailRow());
    const key = 'local-2-1';
    final pick =
        File(
            p.join(
              h.documents.path,
              'unsynced',
              account,
              'local-1-1',
              'waypoints',
              key,
              'pick.jpg',
            ),
          )
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync([8]);
    final missing = _legacyFile(h, waypointId, 'gone.jpg');
    final point = waypointRow(photos: [first])..['author'] = 'actor-$account';
    final orphan = WaypointEntity.fromModel(Waypoint.fromJson(point))
      ..localKey = key
      ..localPhotos = [pick.path, missing.path];
    h.store.box<WaypointEntity>().put(orphan);
    expect(orphan.trail.targetId, 0);
    h.adapter
      ..inventory(trailRow(waypoints: [point]))
      ..photo(first, [3]);

    await update(h);
    final attached = h.stored.waypoints.single;
    expect(attached.obxId, orphan.obxId);
    expect(attached.localKey, key);
    final references = {...attached.localPhotos, ...h.waypointCopies(attached)};
    expect(references, contains(pick.path));
    expect(references, isNot(contains(missing.path)));
    expect(
      references.map(h.bytes),
      unorderedEquals([
        [8],
        [3],
      ]),
    );

    h.adapter.inventory(trailRow());
    await update(h);
    final remaining = h.stored.waypoints.single;
    expect(remaining.obxId, orphan.obxId);
    expect(remaining.localPhotos, [pick.path]);
    expect(pick.readAsBytesSync(), [8]);
  });

  test('an unlinked waypoint cannot expose or clean bytes from another cache directory', () async {
    final h = OfflineTrailFixture();
    await h.seed(trailRow());
    final otherCache =
        File(
            p.join(
              h.documents.path,
              'library',
              'another-trail',
              'waypoints',
              waypointId,
              'photos',
              'unrelated.jpg',
            ),
          )
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync([9]);
    final point = waypointRow()..['author'] = 'actor-$account';
    final orphan = WaypointEntity.fromModel(Waypoint.fromJson(point))
      ..localPhotos = [otherCache.path];
    h.store.box<WaypointEntity>().put(orphan);
    h.adapter.inventory(trailRow(waypoints: [point]));

    expect((await update(h)).isPartial, isFalse);
    expect(h.stored.waypoints.single.obxId, orphan.obxId);
    expect(h.stored.waypoints.single.localPhotos, isEmpty);
    expect(otherCache.readAsBytesSync(), [9]);
  });

  test('APP-WP-ORPHAN-03 reuses an actual stamped default-author row, not its old data', () async {
    final h = OfflineTrailFixture();
    const localId = 'local-1-1';
    const key = 'local-2-1';
    final pick =
        File(
            p.join(
              h.documents.path,
              'unsynced',
              account,
              localId,
              'waypoints',
              key,
              'pick.jpg',
            ),
          )
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync([7]);
    final local = WaypointEntity.fromModel(
      Waypoint.fromJson(waypointRow(id: '', name: 'Unuploaded name'))
          .copyWith(localKey: key),
    )..localPhotos = [pick.path];
    final parent = TrailEntity.fromModel(trailModel(trailRow(id: localId)))
      ..owner = account
      ..localId = localId
      ..waypoints.add(local);
    h.store.box<TrailEntity>().put(parent);
    writeServerWaypointId(
      h.store,
      localId: localId,
      waypointLocalKey: key,
      serverWaypointId: waypointId,
      serverPhotoFilenames: [second],
    );
    final orphan = h.store.box<WaypointEntity>().get(local.obxId)!;
    expect(orphan.id, waypointId);
    expect(orphan.author, '000000000000000');
    expect(orphan.localKey, key);
    expect(orphan.localPhotos, [pick.path]);
    h.store.box<TrailEntity>().remove(parent.obxId);

    final point = waypointRow(photos: [first])..['author'] = 'actor-$account';
    final row = trailRow(waypoints: [point]);
    h.adapter
      ..inventory(row)
      ..photo(first, [3]);
    await h.service.downloadTrail(trailModel(row), savedByUserId: account);

    final after = h.stored.waypoints.single;
    expect(after.obxId, orphan.obxId);
    expect(after.trail.targetId, h.stored.obxId);
    expect(after.localKey, isNull);
    expect(after.name, 'Water');
    expect(after.author, 'actor-$account');
    expect(after.photos, [first]);
    expect({...after.localPhotos, ...h.waypointCopies(after)}.map(h.bytes), [
      [3],
    ]);
    expect(pick.readAsBytesSync(), [7]);
  });

  for (final member in [true, false]) {
    test(
      'orphan bytes require membership and exact current storage (member=$member)',
      () async {
        final h = OfflineTrailFixture();
        if (member) await h.seed(trailRow());
        const filename = 'legacy_ab123cd456.jpg';
        const changed = 'new_ab123cd456.jpg';
        final current = _legacyFile(h, waypointId, filename)
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync([2]);
        final moved =
            File(
                p.join(
                  h.root.path,
                  'Documents',
                  p.relative(current.path, from: h.documents.path),
                ),
              )
              ..parent.createSync(recursive: true)
              ..writeAsBytesSync([7]);
        final currentChanged = _legacyFile(h, waypointId, changed)
          ..writeAsBytesSync([8]);
        final movedChanged = File(p.join(moved.parent.path, changed))
          ..writeAsBytesSync([9]);
        const key = 'local-2-1';
        final pick =
            File(
                p.join(
                  h.documents.path,
                  'unsynced',
                  account,
                  'local-1-1',
                  'waypoints',
                  key,
                  'pick.jpg',
                ),
              )
              ..parent.createSync(recursive: true)
              ..writeAsBytesSync([5]);
        final point = waypointRow(photos: [filename, changed])
          ..['author'] = 'actor-$account';
        final orphan = WaypointEntity.fromModel(Waypoint.fromJson(point))
          ..localKey = member ? null : key
          ..localPhotos = [
            current.path,
            moved.path,
            movedChanged.path,
            if (!member) pick.path,
          ];
        h.store.box<WaypointEntity>().put(orphan);
        final row = trailRow(waypoints: [point]);
        h.adapter
          ..inventory(row)
          ..photo('/api/v1/files/waypoints/$waypointId/$filename', [
            0,
          ], status: 404)
          ..photo('/api/v1/files/waypoints/$waypointId/$changed', [
            0,
          ], status: 503);
        if (!member) h.selectAccount(otherAccount);

        final result = member
            ? await update(h)
            : await h.service.downloadTrail(
                trailModel(row),
                savedByUserId: otherAccount,
              );
        expect(result.photosKept, member ? 1 : 0);
        expect(result.photosUnavailable, member ? 1 : 2);
        final after = h.stored.waypoints.single;
        expect(after.obxId, orphan.obxId);
        expect(after.localKey, isNull);
        expect(
          {...after.localPhotos, ...h.waypointCopies(after)}.map(h.bytes),
          member
              ? [
                  [2],
                ]
              : isEmpty,
        );
        expect(current.readAsBytesSync(), [2]);
        expect(moved.readAsBytesSync(), [7]);
        expect(currentChanged.readAsBytesSync(), [8]);
        expect(movedChanged.readAsBytesSync(), [9]);
        expect(pick.readAsBytesSync(), [5]);
      },
    );
  }

  test(
    'a native markerless server cannot adopt a waypoint, even before staging',
    () async {
      final h = OfflineTrailFixture();
      final point = waypointRow()..['collectionId'] = 'goeo2ubp103rzp9';
      final orphan = WaypointEntity.fromModel(Waypoint.fromJson(point));
      h.store.box<WaypointEntity>().put(orphan);
      final row = trailRow(
        photos: ['old_ab123cd456.jpg'],
        waypoints: [point],
        gpx: true,
      )..['collectionId'] = 'e864strfxo14pm4';
      h.adapter.inventory(row, marked: false);

      await expectLater(
        h.service.downloadTrail(trailModel(row), savedByUserId: account),
        throwsA(TrailDownloadFailure.inventoryUnavailable),
      );
      expect(h.adapter.requests.single.uri.path, trailPath);
      expect(h.files, isEmpty);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(
        h.store.box<WaypointEntity>().get(orphan.obxId)!.trail.targetId,
        0,
      );
    },
  );

  test('a same-id waypoint attached to a different live trail still blocks the write', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    await h.seed(trailRow(photos: [first]));
    final before = h.stored;
    final other = TrailEntity.fromModel(
      trailModel(trailRow(id: 'another-trail')),
    );
    h.store.box<TrailEntity>().put(other);
    final point = waypointRow(photos: [first])..['author'] = _waypointAuthor;
    final live = _legacyWaypoint(h, other, point, []);
    final oldFiles = h.files;
    h.adapter
      ..inventory(trailRow(photos: [first], waypoints: [point]))
      ..photo(first, [2]);

    await expectLater(update(h), throwsA(TrailDownloadFailure.changed));
    expect(
      h.store.box<WaypointEntity>().get(live.obxId)!.trail.targetId,
      other.obxId,
    );
    final unchanged = h.store.box<TrailEntity>().get(before.obxId)!;
    expect(unchanged.waypoints, isEmpty);
    expect(unchanged.photos, before.photos);
    expect(h.bytes(before.photos.single), [1]);
    expect(h.files, oldFiles);
  });

  test('OFF-GPX-04 a verified historic route-only GPX is not a failed route refresh', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    final row = trailRow(photos: [first], gpx: true);
    await h.seed(row, gpx: _routeOnly);
    h.adapter
      ..inventory(row)
      ..gpx(_routeOnly)
      ..photo(first, [2]);

    expect((await update(h)).isPartial, isFalse);
    expect(h.stored.gpxData, _routeOnly);
    expect(h.stored.navCacheJson, isNull);
    expect(h.bytes(h.stored.photos.single), [2]);
    expect(h.adapter.requests.any((r) => r.uri.path == navPath), isFalse);
  });

  for (final missing in [true, false]) {
    test(
      '${missing ? 'missing' : 'unparseable'} replacement cannot wipe a valid non-navigable GPX',
      () async {
        final h = OfflineTrailFixture();
        h.adapter.photo(first, [1]);
        await h.seed(trailRow(photos: [first], gpx: true), gpx: _routeOnly);
        final before = h.stored;
        h.adapter
          ..inventory(trailRow(gpx: !missing))
          ..gpx('<gpx><');

        await expectLater(
          update(h),
          throwsA(TrailDownloadFailure.routeUnavailable),
        );
        expect(h.stored.gpxData, _routeOnly);
        expect(h.stored.navCacheJson, isNull);
        expect(h.stored.photos, before.photos);
        expect(h.bytes(before.photos.single), [1]);
      },
    );
  }

  for (final status in [404, 503]) {
    test(
      'SEC-1559-01 a new member cannot claim another account’s files after HTTP $status',
      () async {
        final h = OfflineTrailFixture();
        h.adapter
          ..photo(first, [1])
          ..photo(second, [2]);
        final row = trailRow(photos: [first, second], gpx: true);
        await h.seed(row, gpx: originalGpx);
        final before = h.stored;
        final files = h.files;
        h.selectAccount(otherAccount);
        h.adapter
          ..inventory(row)
          ..gpx(originalGpx)
          ..json(navPath, {'message': 'temporary'}, status: 503)
          ..photo(first, [0], status: status)
          ..photo(second, [3]);

        final failure = await errorFrom(
          h.service.downloadTrail(trailModel(row), savedByUserId: otherAccount),
        );
        expect(h.stored.savedByUserIds, [account]);
        expect(h.stored.photos, before.photos);
        expect(h.stored.photos.map(h.bytes), [
          [1],
          [2],
        ]);
        expect(h.stored.gpxData, before.gpxData);
        expect(h.stored.navCacheJson, before.navCacheJson);
        expect(h.files, files);
        expect(failure.toString(), contains('firstClaimPhotosUnavailable'));

        h.adapter.photo(first, [4]);
        final result = await h.service.downloadTrail(
          trailModel(row),
          savedByUserId: otherAccount,
        );
        expect(result.photosKept, 0);
        expect(result.navigation, OfflineNavigationWarning.kept);
        expect(h.stored.savedByUserIds, [account, otherAccount]);
        expect(h.stored.photos.map(h.bytes), [
          [4],
          [3],
        ]);
      },
    );
  }

  test('removing present membership during a Download cannot be undone by its commit', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    final row = trailRow(photos: [first]);
    await h.seed(row);
    final before = h.stored;
    before.savedByUserIds = [account, otherAccount];
    h.store.box<TrailEntity>().put(before);
    final files = h.files;
    var removed = false;
    h.adapter
      ..inventory(row)
      ..photo(first, [2]);

    await expectLater(
      h.service.downloadTrail(
        trailModel(row),
        savedByUserId: account,
        onProgress: (done, total) {
          if (done != total || removed) return;
          removed = true;
          h.store.box<TrailEntity>().put(
            h.stored..savedByUserIds = [otherAccount],
          );
        },
      ),
      throwsA(TrailDownloadFailure.changed),
    );
    expect(removed, isTrue);
    expect(h.stored.savedByUserIds, [otherAccount]);
    expect(h.stored.photos, before.photos);
    expect(h.bytes(before.photos.single), [1]);
    expect(h.files, files);
  });

  for (final hasCopy in [false, true]) {
    test(
      'verified copy asset with file="" and HTTP404 is per-photo (${hasCopy ? 'kept' : 'missing'})',
      () async {
        final h = OfflineTrailFixture();
        h.adapter
          ..photo(first, [1])
          ..photo(second, [2]);
        await h.seed(trailRow(photos: [if (hasCopy) first else second]));
        final row = trailRow(photos: [first, second]);
        row['expand']['trail_assets_via_trail'] = [
          for (final asset in ['asset0000000001', 'asset0000000002'])
            {
              'trail': trailId,
              'asset': asset,
              'expand': {
                'asset': {
                  'id': asset,
                  'type': 'photo',
                  'file': '',
                  'storage_mode': asset == 'asset0000000001'
                      ? 'copy'
                      : 'link_private',
                },
              },
            },
        ];
        h.adapter
          ..inventory(row)
          ..photo(first, [0], status: 404)
          ..photo(second, [3]);

        final result = await update(h);
        expect(result.photosKept, hasCopy ? 1 : 0);
        expect(result.photosUnavailable, hasCopy ? 0 : 1);
        expect(h.stored.photos.map(h.bytes), [
          if (hasCopy) [1],
          [3],
        ]);
      },
    );
  }
}
