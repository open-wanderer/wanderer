import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/glyph_sprite_cache_paths.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/download_notification_provider.dart';
import 'package:wanderer/provider/glyph_sprite_cache_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_download_provider.dart';
import 'package:wanderer/provider/trail/trail_download_state_provider.dart';
import 'package:wanderer/services/download_notification_service.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/store/local_trail_store.dart';

import '../../services/support/offline_trail_fixture.dart';

class _Api extends Api {
  _Api(this.client);
  final Dio client;
  @override
  Dio build() => client;
}

class _ObjectBox extends ObjectBox {
  _ObjectBox(this.store);
  final Store store;
  @override
  Store build() => store;
}

class _Notifications extends DownloadNotificationService {
  _Notifications({this.heldTitle});

  final String? heldTitle;
  final started = Completer<void>();
  final release = Completer<void>();
  final events = <String>[];
  final progressTitles = <String>[];
  String? displayed;

  @override
  Future<void> showProgress(String name, int done, int total) async {
    events.add('progress');
    progressTitles.add(name);
    if (name == heldTitle && !started.isCompleted) {
      started.complete();
      await release.future;
    }
    displayed = name;
  }

  @override
  Future<void> showTrailOutcome(String name, String message) async {
    displayed = name;
    events.add(message);
  }

  @override
  Future<void> dismiss() async {
    displayed = null;
    events.add('dismiss');
  }
}

class _GlyphCache extends GlyphSpriteCache {
  @override
  Future<GlyphSpriteCachePaths> build() async => const GlyphSpriteCachePaths(
    root: '/unused',
    glyphBase: '/unused',
    spriteLightBase: '/unused',
    spriteDarkBase: '/unused',
  );
}

({ProviderContainer container, _Notifications notifications}) _providers(
  OfflineTrailFixture h, {
  String? heldTitle,
}) {
  final notifications = _Notifications(heldTitle: heldTitle);
  final container = ProviderContainer(
    overrides: [
      objectBoxProvider.overrideWith(() => _ObjectBox(h.store)),
      apiProvider.overrideWith(() => _Api(h.api)),
      subcategoryProvider.overrideWithValue(const []),
      trailDownloadServiceProvider.overrideWithValue(h.service),
      glyphSpriteCacheProvider.overrideWith(_GlyphCache.new),
      downloadNotificationServiceProvider.overrideWithValue(notifications),
    ],
  );
  addTearDown(container.dispose);
  return (container: container, notifications: notifications);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final location in ['trail', 'server waypoint', 'local waypoint']) {
    test(
      'DEFER-02 an empty server inventory still warns about a picked $location photo',
      () async {
        final h = OfflineTrailFixture();
        const localId = 'local-10-1';
        const key = 'local-11-1';
        final onTrail = location == 'trail';
        final serverWaypoint = location == 'server waypoint';
        final dir = onTrail
            ? unsyncedTrailPhotoDir(h.documents.path, account, localId)
            : unsyncedWaypointPhotoDir(h.documents.path, account, localId, key);
        final pick = File(path.join(dir, 'picked.jpg'))
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync([7]);
        final row = TrailEntity.fromModel(trailModel(trailRow(id: localId)))
          ..owner = account
          ..localId = localId
          ..syncState = TrailSyncState.pending
          ..localPhotos = [if (onTrail) pick.path];
        if (!onTrail) {
          row.waypoints.add(
            WaypointEntity.fromModel(
              Waypoint.fromJson(waypointRow(id: '')).copyWith(localKey: key),
            )..localPhotos = [pick.path],
          );
        }
        h.store.box<TrailEntity>().put(row);
        writeServerTrailId(
          h.store,
          localId: localId,
          serverId: trailId,
          serverPhotoFilenames: [],
        );
        if (serverWaypoint) {
          writeServerWaypointId(
            h.store,
            localId: localId,
            waypointLocalKey: key,
            serverWaypointId: waypointId,
          );
        }
        final online = trailRow(
          name: 'Online title',
          waypoints: [if (serverWaypoint) waypointRow()],
        )..['author'] = 'actor-$account';
        h.adapter.inventory(online);
        final original = h.stored;
        final previousPoint = original.waypoints.firstOrNull;
        final files = h.files;
        final p = _providers(h);
        await p.container
            .read(downloadingTrailIdsProvider.notifier)
            .download(trailModel(online));
        expect(h.adapter.requests.single.uri.path, trailPath);
        expect(
          h.adapter.requests.single.queryParameters['photoInventory'],
          'required',
        );
        final toast = p.container.read(toastProvider).last;
        expect(toast.type, ToastType.warning);
        expect(toast.text, contains('Update the offline copy after syncing'));
        expect(p.notifications.events.last, toast.text);
        expect(
          p.notifications.events,
          isNot(contains('Saved for offline use')),
        );
        h.reopen();
        final persisted = h.stored;
        expect(persisted.obxId, original.obxId);
        expect(persisted.savedByUserIds, [account]);
        expect(persisted.name, original.name);
        expect(persisted.owner, account);
        expect(persisted.localId, localId);
        expect(persisted.syncState, TrailSyncState.pending);
        expect(persisted.photos, isEmpty);
        expect(persisted.localPhotos, original.localPhotos);
        expect(persisted.waypoints.map((w) => w.id), [
          if (previousPoint != null) previousPoint.id,
        ]);
        if (previousPoint != null) {
          expect(persisted.waypoints.single.obxId, previousPoint.obxId);
          expect(
            persisted.waypoints.single.localPhotos,
            previousPoint.localPhotos,
          );
          expect(persisted.waypoints.single.photos, isEmpty);
        }
        expect(pick.readAsBytesSync(), [7]);
        expect(h.files, files);
      },
    );
  }

  test('explicit update from a cached display shows a warning for kept and missing photos', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    await h.seed(trailRow(photos: [first]));
    h.adapter
      ..inventory(trailRow(photos: [first, second, third]))
      ..photo(first, [0], status: 503)
      ..photo(second, [0], status: 503)
      ..photo(third, [3]);
    final p = _providers(h);
    final cached = h.stored.toModel();

    await p.container.read(downloadingTrailIdsProvider.notifier).update(cached);
    final toast = p.container.read(toastProvider).single;
    expect(toast.type, ToastType.warning);
    expect(toast.text, contains('kept the saved copies'));
    expect(toast.text, contains('no saved copy'));
    expect(p.notifications.events.last, toast.text);
    expect(p.container.read(downloadingTrailIdsProvider), isEmpty);
    expect(h.stored.photos.map(h.bytes), [
      [1],
      [3],
    ]);
  });

  test('inventory unavailable gives a reconnect hint, not success; verified update then succeeds', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    await h.seed(trailRow(photos: [first]));
    final cached = h.stored.toModel();
    final before = h.stored.photos;
    final p = _providers(h);
    final notifier = p.container.read(downloadingTrailIdsProvider.notifier);
    h.adapter.json(trailPath, {
      'message': 'asset_inventory_unavailable',
    }, status: 503);

    await notifier.update(cached);
    final error = p.container.read(toastProvider).last;
    expect(error.type, ToastType.error);
    expect(error.text, contains('offline copy is unchanged'));
    expect(error.text, contains('Reconnect and try again'));
    expect(p.notifications.events.last, error.text);
    expect(h.stored.photos, before);
    expect(h.bytes(before.single), [1]);

    h.adapter.inventory(trailRow());
    await notifier.update(cached);
    final success = p.container.read(toastProvider).last;
    expect(success.type, ToastType.success);
    expect(p.notifications.events.last, 'Offline trail updated');
    expect(h.stored.photos, isEmpty);
    expect(p.container.read(downloadingTrailIdsProvider), isEmpty);
  });

  test(
    'session renewal during proof aborts even for the same account and base',
    () async {
      final h = OfflineTrailFixture();
      h.adapter.photo(first, [1]);
      await h.seed(trailRow(photos: [first]));
      final p = _providers(h);
      final api = p.container.read(apiProvider.notifier);
      final before = h.stored.photos;
      h.adapter.handlers[trailPath] = (_) {
        api.renewSession();
        return ResponseBody.fromString(
          jsonEncode(trailRow()),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
            'X-Wanderer-Photo-Inventory': ['complete'],
          },
        );
      };

      await p.container
          .read(downloadingTrailIdsProvider.notifier)
          .update(h.stored.toModel());
      expect(h.stored.photos, before);
      expect(h.bytes(before.single), [1]);
      expect(p.container.read(toastProvider), isEmpty);
      expect(p.notifications.events.last, 'dismiss');
      expect(p.container.read(downloadingTrailIdsProvider), isEmpty);
    },
  );

  test('alternate Download entry refuses a cached display before starting a request', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    await h.seed(trailRow(photos: [first]));
    final p = _providers(h);
    final before = h.stored.photos;

    await p.container
        .read(downloadingTrailIdsProvider.notifier)
        .download(h.stored.toModel());
    expect(h.adapter.requests, isEmpty);
    expect(h.stored.photos, before);
    expect(h.bytes(before.single), [1]);
    expect(p.container.read(toastProvider).single.type, ToastType.error);
    expect(p.notifications.events, isEmpty);
  });

  test('OFF-NOTIFY-03 logout clears an ongoing Download after its in-flight progress', () async {
    final h = OfflineTrailFixture();
    h.adapter.photo(first, [1]);
    final p = _providers(h, heldTitle: 'Previous download');
    final notifier = p.container.read(downloadingTrailIdsProvider.notifier);
    final pending = notifier.download(
      trailModel(trailRow(name: 'Previous download', photos: [first])),
    );
    await p.notifications.started.future;
    p.container.read(apiProvider.notifier).cancelPendingRequests();
    p.notifications.release.complete();
    await pending;

    expect(p.notifications.events, ['progress', 'dismiss']);
    expect(p.notifications.displayed, isNull);
    expect(p.container.read(downloadingTrailIdsProvider), isEmpty);
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
  });

  test('a cancelled Update cannot dismiss a replacement Download on the same notice slot', () async {
    final h = OfflineTrailFixture();
    await h.seed(trailRow(name: 'Previous update'));
    final hOld = h.stored.toModel();
    final p = _providers(h, heldTitle: hOld.name);
    final notifier = p.container.read(downloadingTrailIdsProvider.notifier);
    final request = Completer<void>();
    final releaseResponse = Completer<void>();
    h.adapter.handlers[trailPath] = (_) async {
      request.complete();
      await releaseResponse.future;
      return ResponseBody.fromString(
        jsonEncode(trailRow()),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
          'X-Wanderer-Photo-Inventory': ['complete'],
        },
      );
    };
    final stale = notifier.update(hOld);
    await p.notifications.started.future;
    await request.future;
    p.container.read(apiProvider.notifier).cancelPendingRequests();
    final newer = notifier.download(
      trailModel(trailRow(id: 'newer-trail', name: 'New download')),
    );
    p.notifications.release.complete();
    releaseResponse.complete();
    await Future.wait([stale, newer]);

    expect(p.notifications.events, isNot(contains('dismiss')));
    expect(p.notifications.events.last, 'Saved for offline use');
    expect(p.notifications.displayed, 'New download');
    expect(p.container.read(downloadingTrailIdsProvider), isEmpty);
  });

  for (final newerActive in [true, false]) {
    test(
      'OFF-NOTIFY-04 a displaced Update can finish only on an idle slot (newer active=$newerActive)',
      () async {
        final h = OfflineTrailFixture();
        await h.seed(trailRow(name: 'Earlier update'));
        final earlier = h.stored.toModel();
        final p = _providers(h);
        final notifier = p.container.read(downloadingTrailIdsProvider.notifier);
        final oldRequest = Completer<void>();
        final oldResponse = Completer<void>();
        final newRequest = Completer<void>();
        final newResponse = Completer<void>();
        addTearDown(() {
          if (!oldResponse.isCompleted) oldResponse.complete();
          if (!newResponse.isCompleted) newResponse.complete();
        });
        h.adapter
          ..inventory(trailRow(photos: [first]))
          ..photo(first, [1])
          ..photo(second, [2]);
        final firstPhoto = h.adapter.handlers[first]!;
        final secondPhoto = h.adapter.handlers[second]!;
        h.adapter.handlers[first] = (options) async {
          oldRequest.complete();
          await oldResponse.future;
          return firstPhoto(options);
        };
        h.adapter.handlers[second] = (options) async {
          newRequest.complete();
          await newResponse.future;
          return secondPhoto(options);
        };

        final update = notifier.update(earlier);
        await oldRequest.future;
        final download = notifier.download(
          trailModel(
            trailRow(id: 'newer-trail', name: 'New download', photos: [second]),
          ),
        );
        await newRequest.future;
        if (!newerActive) {
          newResponse.complete();
          await download;
        }
        expect(p.notifications.displayed, 'New download');

        final before = p.notifications.events.length;
        final oldTicks = p.notifications.progressTitles
            .where((title) => title == earlier.name)
            .length;
        oldResponse.complete();
        await update;
        expect(
          p.notifications.progressTitles.where(
            (title) => title == earlier.name,
          ),
          hasLength(oldTicks),
        );
        expect(
          p.notifications.events.skip(before),
          newerActive ? everyElement('progress') : ['Offline trail updated'],
        );
        expect(
          p.notifications.displayed,
          newerActive ? 'New download' : earlier.name,
        );
        if (newerActive) {
          newResponse.complete();
          await download;
          expect(p.notifications.events.last, 'Saved for offline use');
        }
      },
    );
  }
}
