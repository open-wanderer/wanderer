import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/store/local_trail_store.dart';

import 'support/offline_trail_fixture.dart';

const _localId = 'local-10-1';
const _keptKey = 'local-11-1';
const _deletedKey = 'local-12-1';
const _deletedId = 'waypoint0000002';
const _actor = 'actor-$account';

class _Api extends Api {
  _Api(this.client);
  final Dio client;
  @override
  Dio build() => client;
}

File _write(String path, int byte) => File(path)
  ..parent.createSync(recursive: true)
  ..writeAsBytesSync([byte]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final discard in [false, true]) {
    test(
      'V3-APP-01 ${discard ? 'discard' : 'retirement and strict Update'} detach only the finished capture waypoint picks',
      () async {
        final h = OfflineTrailFixture();
        final documents = h.documents.path;
        File ownPick(String key) => _write(
          p.join(
            unsyncedWaypointPhotoDir(documents, account, _localId, key),
            'pick.jpg',
          ),
          1,
        );
        final keptPick = ownPick(_keptKey);
        final deletedPick = ownPick(_deletedKey);
        final hash = sha256
            .convert(utf8.encode('$server$first'))
            .toString()
            .substring(0, 24);
        final library = _write(
          p.join(
            documents,
            'library',
            trailId,
            'waypoints',
            waypointId,
            'photos',
            hash,
          ),
          7,
        );
        File otherPick(String root, String owner, String localId, int byte) =>
            _write(
              p.join(
                unsyncedWaypointPhotoDir(root, owner, localId, _keptKey),
                'pick.jpg',
              ),
              byte,
            );
        final outside = [
          otherPick(documents, otherAccount, _localId, 2),
          otherPick(documents, account, 'local-10-11', 3),
          otherPick(
            p.join(h.root.path, 'old', 'Documents'),
            account,
            _localId,
            4,
          ),
        ];
        final capture =
            TrailEntity.fromModel(trailModel(trailRow(id: _localId)))
              ..localId = _localId
              ..owner = account
              ..syncState = TrailSyncState.pending;
        final kept =
            WaypointEntity.fromModel(
                Waypoint.fromJson(waypointRow(id: ''))
                    .copyWith(localKey: _keptKey),
              )
              ..localPhotos = [
                keptPick.path,
                ...outside.map((f) => f.path),
                library.path,
              ];
        final deleted = WaypointEntity.fromModel(
          Waypoint.fromJson(waypointRow(id: ''))
              .copyWith(localKey: _deletedKey),
        )..localPhotos = [deletedPick.path];
        capture.waypoints.addAll([kept, deleted]);
        h.store.box<TrailEntity>().put(capture);
        writeServerTrailId(h.store, localId: _localId, serverId: trailId);
        writeServerWaypointId(
          h.store,
          localId: _localId,
          waypointLocalKey: _keptKey,
          serverWaypointId: waypointId,
          serverPhotoFilenames: [first],
        );
        writeServerWaypointId(
          h.store,
          localId: _localId,
          waypointLocalKey: _deletedKey,
          serverWaypointId: _deletedId,
          serverPhotoFilenames: [second],
        );
        final point = waypointRow(photos: [first])..['author'] = _actor;
        final online = trailRow(
          waypoints: [
            point,
            waypointRow(id: _deletedId, photos: [second])..['author'] = _actor,
          ],
        )..['author'] = _actor;
        h.adapter.inventory(online);
        await h.service.downloadTrail(
          trailModel(online),
          savedByUserId: account,
        );
        expect(h.stored.syncState, TrailSyncState.pending);
        expect(
          h.store.box<WaypointEntity>().get(kept.obxId)!.localPhotos,
          contains(keptPick.path),
        );
        expect(h.store.box<WaypointEntity>().get(deleted.obxId)!.localPhotos, [
          deletedPick.path,
        ]);
        expect(keptPick.readAsBytesSync(), [1]);
        expect(deletedPick.readAsBytesSync(), [1]);

        final container = ProviderContainer(
          overrides: [
            objectBoxProvider.overrideWithValue(h.store),
            apiProvider.overrideWith(() => _Api(h.api)),
          ],
        );
        addTearDown(container.dispose);
        final sync = container.read(trailSyncProvider.notifier);
        h.adapter.requests.clear();
        if (discard) {
          h.adapter.json(trailPath, {});
          expect(
            await sync.deleteUnsynced(_localId),
            UnsyncedDeleteResult.deleted,
          );
          expect(h.adapter.requests.single.method, 'DELETE');
        } else {
          h.adapter.json('/api/v1/health', {'status': 'ok'});
          await sync.drainIfOnline();
          expect(sync.serverIdForRetired(_localId), trailId);
        }
        expect(
          Directory(unsyncedTrailPhotoDir(documents, account, _localId))
              .existsSync(),
          isFalse,
        );
        expect(library.readAsBytesSync(), [7]);
        expect(outside.map((f) => f.readAsBytesSync()), [
          [2],
          [3],
          [4],
        ]);
        final retained = h.stored;
        expect(retained.obxId, capture.obxId);
        expect(retained.savedByUserIds, [account]);
        expect(retained.owner, isNull);
        expect(retained.localId, isNull);
        expect(retained.syncState, TrailSyncState.synced);
        final retiredKept = h.store.box<WaypointEntity>().get(kept.obxId)!;
        final retiredDeleted = h.store.box<WaypointEntity>().get(
          deleted.obxId,
        )!;
        expect(retiredKept.photos, [first]);
        expect(retiredDeleted.photos, [second]);

        if (!discard) {
          h.adapter.requests.clear();
          h.adapter
            ..inventory(trailRow(waypoints: [point])..['author'] = _actor)
            ..photo(first, [8]);
          await h.service.refreshTrail(trailId, savedByUserId: account);
          expect(
            h.adapter.requests.first.queryParameters['photoInventory'],
            'required',
          );
          expect(h.stored.waypoints.map((w) => w.id), [waypointId]);
          expect(h.store.box<WaypointEntity>().get(deleted.obxId), isNull);
          expect(h.stored.waypoints.single.localPhotos.map(h.bytes), [
            [2],
            [3],
            [4],
            [8],
          ]);
          expect(library.existsSync(), isFalse);
        }
        expect(retiredKept.localPhotos, [
          ...outside.map((f) => f.path),
          library.path,
        ]);
        expect(retiredDeleted.localPhotos, isEmpty);
      },
    );
  }
}
