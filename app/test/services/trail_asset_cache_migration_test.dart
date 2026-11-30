import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:wanderer/services/trail_download_service.dart';

import 'support/offline_trail_fixture.dart';

const _trailCollection = 'e864strfxo14pm4';
const _waypointCollection = 'goeo2ubp103rzp9';
const _assetCollection = 'assetcollect001';
const _trailFilename = 'ridge_ab123cd456.jpg';
const _waypointFilename = 'water_xy123zt456.jpg';
const _trailAssetId = 'asset0000000001';
const _waypointAssetId = 'asset0000000002';
const _legacyTrailPath =
    '/api/v1/files/$_trailCollection/$trailId/$_trailFilename';
const _legacyWaypointPath =
    '/api/v1/files/$_waypointCollection/$waypointId/$_waypointFilename';
const _assetTrailPath =
    '/api/v1/files/$_assetCollection/$_trailAssetId/$_trailFilename';
const _filelessTrailPath = '/api/v1/assets/$_trailAssetId/file';
const _assetWaypointPath =
    '/api/v1/files/$_assetCollection/$_waypointAssetId/$_waypointFilename';
const _trailBytes = [17, 22, 43];
const _waypointBytes = [26, 33, 54];

// The migration keeps the native filename, but stores it under a new asset
// ID. The strict response lists the copy and its link; lineage that could
// establish a legacy-to-asset match is not part of this wire proof.
Map<String, dynamic> _assetExpand(
  String field,
  String recordId,
  String assetId,
  String filename, {
  required bool empty,
}) {
  final asset = {
    'id': assetId,
    'collectionId': _assetCollection,
    'collectionName': 'assets',
    'file': filename,
    'type': 'photo',
    'storage_mode': 'copy',
    'remote_status': 'available',
  };
  return {
    '${field}_assets_via_$field': [
      if (!empty)
        {
          'id': field == 'trail' ? 'link00000000001' : 'link00000000002',
          field: recordId,
          'asset': assetId,
          if (field == 'trail') 'is_thumbnail': true,
          'expand': {'asset': asset},
        },
    ],
    'assets_via_$field': [if (!empty) asset],
  };
}

Map<String, dynamic> _strictInventory({
  bool empty = false,
  bool filelessTrail = false,
}) {
  final waypoint =
      waypointRow(
          name: 'After upgrade waypoint',
          photos: empty ? [] : [_assetWaypointPath],
        )
        ..['collectionId'] = _waypointCollection
        ..['expand'] = _assetExpand(
          'waypoint',
          waypointId,
          _waypointAssetId,
          _waypointFilename,
          empty: empty,
        );
  return trailRow(
      name: 'After upgrade trail',
      photos: empty
          ? []
          : [filelessTrail ? _filelessTrailPath : _assetTrailPath],
    )
    ..['collectionId'] = _trailCollection
    ..['expand'] = {
      'waypoints_via_trail': [waypoint],
      ..._assetExpand(
        'trail',
        trailId,
        _trailAssetId,
        filelessTrail ? '' : _trailFilename,
        empty: empty,
      ),
    };
}

typedef _Refs = ({String trail, String waypoint});

void _expectManagedKey(String path, String identity) {
  final key = sha256
      .convert(utf8.encode('$server/api/v1:$identity'))
      .toString()
      .substring(0, 24);
  expect(
    p.basename(path),
    matches(
      '^cache-$key-local-'
      r'\d+-\d+\.jpg$',
    ),
  );
}

Future<_Refs> _downloadNative(OfflineTrailFixture h) async {
  h.adapter
    ..photo(_legacyTrailPath, _trailBytes)
    ..photo(_legacyWaypointPath, _waypointBytes);
  final legacy = trailRow(
    name: 'Before upgrade trail',
    photos: [_trailFilename],
    waypoints: [
      waypointRow(name: 'Before upgrade waypoint', photos: [_waypointFilename])
        ..['collectionId'] = _waypointCollection,
    ],
  )..['collectionId'] = _trailCollection;
  final result = await h.service.downloadTrail(
    trailModel(legacy),
    savedByUserId: account,
  );
  expect(result.isPartial, isFalse);
  expect(
    h.adapter.requests.map((r) => r.uri.path),
    unorderedEquals([_legacyTrailPath, _legacyWaypointPath]),
  );
  h.adapter
    ..requests.clear()
    ..handlers.clear();
  h.reopen();

  final stored = h.stored;
  final waypoint = stored.waypoints.single;
  final cache = (
    trail: stored.photos.single,
    waypoint: h.waypointCopies(waypoint).single,
  );
  expect(waypoint.photos, [_waypointFilename]);
  _expectManagedKey(
    cache.trail,
    'file:$_trailCollection:$trailId:$_trailFilename',
  );
  _expectManagedKey(
    cache.waypoint,
    'file:$_waypointCollection:$waypointId:$_waypointFilename',
  );
  expect(h.bytes(cache.trail), _trailBytes);
  expect(h.bytes(cache.waypoint), _waypointBytes);
  return cache;
}

Future<TrailDownloadResult> _update(OfflineTrailFixture h) =>
    h.service.refreshTrail(trailId, savedByUserId: account);

void _expectUpdateRequests(OfflineTrailFixture h, List<String> photos) {
  final requests = h.adapter.requests;
  expect(requests.map((r) => r.method), everyElement('GET'));
  expect(requests.first.uri.path, trailPath);
  expect(requests.first.queryParameters['photoInventory'], 'required');
  expect(requests.skip(1).map((r) => r.uri.path), unorderedEquals(photos));
}

Map<String, Object?> _snapshot(OfflineTrailFixture h, _Refs original) {
  List<int>? bytes(String ref) =>
      h.file(ref).existsSync() ? h.bytes(ref) : null;
  final trail = h.stored;
  final waypoint = trail.waypoints.single;
  return {
    'trail title': trail.name,
    'trail refs': trail.photos,
    'waypoint title': waypoint.name,
    'waypoint server photos': waypoint.photos,
    'waypoint cache refs': h.waypointCopies(waypoint),
    'original trail bytes': bytes(original.trail),
    'original waypoint bytes': bytes(original.waypoint),
    'files': h.files,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (where, status, fileless) in [
    ('trail', 404, false),
    ('waypoint', 503, false),
    ('trail', 503, true),
  ]) {
    final endpoint = fileless ? 'fileless asset' : 'asset';
    test(
      'native $where copy survives ambiguous $endpoint GET $status',
      () async {
        final h = OfflineTrailFixture();
        final original = await _downloadNative(h);
        final before = _snapshot(h, original);
        final trailPhoto = fileless ? _filelessTrailPath : _assetTrailPath;
        h.adapter
          ..inventory(_strictInventory(filelessTrail: fileless))
          ..photo(
            trailPhoto,
            _trailBytes,
            status: where == 'trail' ? status : 200,
          )
          ..photo(
            _assetWaypointPath,
            _waypointBytes,
            status: where == 'waypoint' ? status : 200,
          );

        final outcome = await _update(h)
            .then<Object>((result) => result, onError: (Object error) => error);
        _expectUpdateRequests(h, [trailPhoto, _assetWaypointPath]);
        h.reopen();

        expect(
          {
            'outcome': outcome is TrailDownloadResult
                ? 'returned (partial=${outcome.isPartial}, '
                      'kept=${outcome.photosKept}, '
                      'unavailable=${outcome.photosUnavailable})'
                : outcome,
            ..._snapshot(h, original),
          },
          {'outcome': TrailDownloadFailure.photoCopiesUncertain, ...before},
        );
      },
    );
  }

  test(
    'explicitly empty strict inventory retires only referenced copies',
    () async {
      final h = OfflineTrailFixture();
      final original = await _downloadNative(h);
      final unreferenced = h.file(
        p.join(
          p.dirname(original.trail),
          'cache-aaaaaaaaaaaaaaaaaaaaaaaa-local-1-0.jpg',
        ),
      )..writeAsBytesSync([71]);
      h.adapter.inventory(_strictInventory(empty: true));

      expect((await _update(h)).isPartial, isFalse);
      _expectUpdateRequests(h, []);
      h.reopen();

      expect(h.stored.photos, isEmpty);
      expect(h.waypointCopies(h.stored.waypoints.single), isEmpty);
      expect(h.file(original.trail).existsSync(), isFalse);
      expect(h.file(original.waypoint).existsSync(), isFalse);
      expect(h.files, {unreferenced.path});
      expect(unreferenced.readAsBytesSync(), [71]);
    },
  );

  test(
    'fresh asset copies retire native files and remain reusable by key',
    () async {
      final h = OfflineTrailFixture();
      final original = await _downloadNative(h);
      h.adapter
        ..inventory(_strictInventory())
        ..photo(_assetTrailPath, _trailBytes)
        ..photo(_assetWaypointPath, _waypointBytes);

      expect((await _update(h)).isPartial, isFalse);
      _expectUpdateRequests(h, [_assetTrailPath, _assetWaypointPath]);
      h.reopen();
      final current = (
        trail: h.stored.photos.single,
        waypoint: h.waypointCopies(h.stored.waypoints.single).single,
      );
      _expectManagedKey(current.trail, 'asset:$_trailAssetId');
      _expectManagedKey(current.waypoint, 'asset:$_waypointAssetId');
      expect(h.file(original.trail).existsSync(), isFalse);
      expect(h.file(original.waypoint).existsSync(), isFalse);
      expect(h.files, {
        h.file(current.trail).path,
        h.file(current.waypoint).path,
      });
      expect(h.bytes(current.trail), _trailBytes);
      expect(h.bytes(current.waypoint), _waypointBytes);

      final before = _snapshot(h, current);
      h.adapter
        ..requests.clear()
        ..photo(_assetTrailPath, [0], status: 404)
        ..photo(_assetWaypointPath, [0], status: 503);
      final result = await _update(h);
      _expectUpdateRequests(h, [_assetTrailPath, _assetWaypointPath]);
      h.reopen();

      expect(result.isPartial, isTrue);
      expect(result.photosKept, 2);
      expect(result.photosUnavailable, 0);
      expect(_snapshot(h, current), before);
    },
  );
}
