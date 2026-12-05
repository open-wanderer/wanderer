import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/trail/trail_save_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/provider/waypoint/waypoint_provider.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';
import 'package:wanderer/store/app_photo_paths.dart';
import 'package:wanderer/store/local_photo_store.dart';

const _actor = 'ccccccccccccccc';
const _account = 'ddddddddddddddd';
const _stamp = '2026-01-01T00:00:00Z';
const _legacyKeys = {'photos', 'photos+', '+photos', 'photos-', '-photos'};
const _gpx = '<gpx><trk><trkseg><trkpt lat="46" lon="7"/></trkseg></trk></gpx>';

class _Request {
  _Request(RequestOptions options)
    : method = options.method,
      uri = options.uri,
      fileCount = options.data is FormData
          ? (options.data as FormData).files.length
          : 0,
      keys = options.data is FormData
          ? {
              for (final entry in (options.data as FormData).fields) entry.key,
              for (final entry in (options.data as FormData).files) entry.key,
            }
          : options.data is Map
          ? (options.data as Map).keys.cast<String>().toSet()
          : <String>{};
  final String method;
  final Uri uri;
  final Set<String> keys;
  final int fileCount;
}

/// Answers the two server contracts and rejects unrecognised routes and fields.
/// No production network or developer database is involved in the replay.
class _PhotoServer implements HttpClientAdapter {
  _PhotoServer({required this.assets});
  bool assets;
  int? capabilityStatus;
  final requests = <_Request>[];
  final legacyPayloads =
      <({String path, String key, String name, List<int> bytes})>[];
  final gpxPayloads = <String, String>{};
  int? unsupportedAssetStatus;
  final trails = <String, Map<String, dynamic>>{};
  final waypoints = <String, Map<String, dynamic>>{};
  final targetPhotos = <String, List<String>>{};
  final originals = <String, List<int>>{};
  var trailCreates = 0;
  var waypointCreates = 0;
  var fileUploads = 0;
  final uploadedFilenames = <String>[];
  var failAfterFirstFile = false;
  var failedWaypointWrites = 0;
  int? uploadStatus;
  var tagCreates = 0;
  var rejectLegacyPhotos = false;
  var proxyMissing = false;
  int? maxFilesPerRequest;
  var emptyUploadErrors = 0;
  String? invalidLegacyName;

  List<String> photos(String kind, String id) =>
      targetPhotos.putIfAbsent('$kind:$id', () => []);

  Map<String, dynamic> trail(String id) => {
    ...trails[id]!,
    'photos': List<String>.of(photos('trail', id)),
  };

  Map<String, dynamic> waypoint(String id) => {
    ...waypoints[id]!,
    'photos': List<String>.of(photos('waypoint', id)),
  };

  Map<String, dynamic> _asset() {
    fileUploads++;
    final id = 'asset${fileUploads.toString().padLeft(10, '0')}';
    final file = 'photo$fileUploads.jpg';
    final url = '/api/v1/files/assets/$id/$file';
    originals[url] = [fileUploads, 2, 3];
    return {'id': id, 'collectionId': 'assets', 'file': file};
  }

  ResponseBody _json(Object value, [int status = 200]) =>
      ResponseBody.fromString(
        jsonEncode(value),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final request = _Request(options);
    requests.add(request);
    final path = options.uri.path.replaceFirst('/api/v1', '');
    if (options.data case FormData form) {
      final tracked = form.files.where(
        (entry) => entry.key == 'gpx' || _legacyKeys.contains(entry.key),
      );
      if (tracked.isNotEmpty) {
        // Inspect the actual serialized multipart body, not the picked files
        // on disk. The queue must send these bytes before retiring the row.
        final parts = latin1
            .decode(await requestStream!.expand((chunk) => chunk).toList())
            .split('--${form.boundary}');
        for (final entry in tracked) {
          final part = parts.singleWhere(
            (part) => part.contains(
              'name="${entry.key}"; filename="${entry.value.filename}"\r\n',
            ),
          );
          final headersEnd = part.indexOf('\r\n\r\n');
          expect(headersEnd, isNonNegative);
          expect(part, endsWith('\r\n'));
          final bytes = latin1.encode(
            part.substring(headersEnd + 4, part.length - 2),
          );
          if (entry.key == 'gpx') {
            gpxPayloads[path] = utf8.decode(bytes);
          } else {
            legacyPayloads.add((
              path: path,
              key: entry.key,
              name: entry.value.filename!,
              bytes: bytes,
            ));
          }
        }
      }
    }
    if (proxyMissing && (path == '/assets' || path.startsWith('/trail/form'))) {
      return ResponseBody.fromString(
        '404 page not found',
        404,
        headers: {
          Headers.contentTypeHeader: ['text/plain'],
        },
      );
    }
    if (options.data is FormData &&
        (options.data as FormData).files.isNotEmpty) {
      final files = (options.data as FormData).files;
      if (maxFilesPerRequest != null && files.length > maxFilesPerRequest!) {
        return ResponseBody.fromString(
          'Request too large',
          413,
          headers: {
            Headers.contentTypeHeader: ['text/plain'],
          },
        );
      }
      if (!assets &&
          invalidLegacyName != null &&
          files.any((file) => file.value.filename == invalidLegacyName)) {
        return _json({
          'message': 'Failed to update record',
          'data': {
            'photos': {
              'code': 'validation_file_size_limit',
              'message': 'File is too large',
            },
          },
        }, 400);
      }
    }
    if (rejectLegacyPhotos &&
        request.keys.intersection(_legacyKeys).isNotEmpty) {
      return _json({'message': 'trail_photos_form_field_removed'}, 400);
    }
    if (assets) {
      expect(
        request.keys.intersection(_legacyKeys),
        isEmpty,
        reason: '${request.method} ${request.uri} sent a legacy photo key',
      );
    }
    if (path == '/capabilities') {
      expect(options.method, 'GET');
      final status = capabilityStatus ?? (assets ? 200 : 404);
      return _json(assets && status == 200 ? {'assetApi': true} : {}, status);
    }
    if (path == '/health') return _json({'status': 'ok'});
    if (options.method == 'GET' && originals.containsKey(options.uri.path)) {
      final bytes = originals[options.uri.path]!;
      return ResponseBody.fromBytes(
        bytes,
        200,
        headers: {
          Headers.contentLengthHeader: ['${bytes.length}'],
          Headers.contentTypeHeader: [
            options.uri.path.endsWith('.svg') ? 'image/svg+xml' : 'image/jpeg',
          ],
        },
      );
    }
    if (path == '/tag' && options.method == 'PUT') {
      return _json({
        'id': 'tag${(++tagCreates).toString().padLeft(12, '0')}',
        'name': (options.data as Map)['name'],
        'created': _stamp,
        'updated': _stamp,
      });
    }
    if (path == '/trail/form' && options.method == 'PUT') {
      final form = options.data as FormData;
      final fields = Map.fromEntries(form.fields);
      expect(fields['author'], _actor);
      expect(fields['name'], isNotEmpty);
      final id = 'trail${(++trailCreates).toString().padLeft(10, '0')}';
      trails[id] = {
        'id': id,
        'name': fields['name'],
        'description': fields['description'],
        'author': _actor,
        'created': _stamp,
        'updated': _stamp,
      };
      _legacyForm(form, 'trail', id);
      return _json(trail(id));
    }
    if (path.startsWith('/trail/form/') && options.method == 'POST') {
      final id = path.split('/').last;
      final form = options.data as FormData;
      final fields = Map.fromEntries(form.fields);
      expect(fields['id'], id);
      if (fields.containsKey('name')) trails[id]!['name'] = fields['name'];
      if (fields.containsKey('description')) {
        trails[id]!['description'] = fields['description'];
      }
      _legacyForm(form, 'trail', id);
      return _json(trail(id));
    }
    if (path == '/waypoint' && options.method == 'PUT') {
      if (failedWaypointWrites > 0) {
        failedWaypointWrites--;
        return _json({'message': 'Try again'}, 503);
      }
      final body = options.data as Map;
      expect(body['trail'], isNotEmpty);
      final id = 'point${(++waypointCreates).toString().padLeft(10, '0')}';
      waypoints[id] = {
        'id': id,
        'name': body['name'],
        'description': body['description'],
        'lat': body['lat'],
        'lon': body['lon'],
        'author': _actor,
        'trail': body['trail'],
        'created': _stamp,
        'updated': _stamp,
      };
      return _json(waypoint(id));
    }
    final pointFile = RegExp(r'^/waypoint/([^/]+)/file$').firstMatch(path);
    if (pointFile != null && options.method == 'POST') {
      expect(assets, isFalse);
      _legacyForm(options.data as FormData, 'waypoint', pointFile[1]!);
      return _json(waypoint(pointFile[1]!));
    }
    final point = RegExp(r'^/waypoint/([^/]+)$').firstMatch(path);
    if (point != null && {'POST', 'GET'}.contains(options.method)) {
      if (options.method == 'POST') {
        waypoints[point[1]!]!.addAll(
          (options.data as Map).cast<String, dynamic>(),
        );
      }
      return _json(waypoint(point[1]!));
    }
    if (path == '/assets' && options.method == 'PUT') {
      expect(assets, isTrue);
      if (unsupportedAssetStatus != null) {
        return _json({'message': 'not_found'}, unsupportedAssetStatus!);
      }
      if (emptyUploadErrors > 0) {
        emptyUploadErrors--;
        return _json({'message': 'Failed to create record', 'data': {}}, 400);
      }
      if (uploadStatus != null)
        return _json({'message': 'Try again'}, uploadStatus!);
      final form = options.data as FormData;
      final fields = Map.fromEntries(form.fields);
      final kind = [
        'trail',
        'waypoint',
        'summit_log',
      ].singleWhere(fields.containsKey);
      expect(form.files.map((entry) => entry.key).toSet(), {'files'});
      final added = <Map<String, dynamic>>[];
      for (final file in form.files) {
        uploadedFilenames.add(file.value.filename!);
        final asset = _asset();
        added.add(asset);
        photos(kind, fields[kind]!).add(assetPhotoUrl(asset));
        if (failAfterFirstFile) {
          failAfterFirstFile = false;
          return _json({
            'message': 'Upload interrupted',
            'detail': {
              'uploadedAssets': added,
              'attachedAssets': added,
              'completedFileCount': 1,
            },
          }, 503);
        }
      }
      return _json(added);
    }
    final asset = RegExp(r'^/assets/([^/]+)$').firstMatch(path);
    if (asset != null && options.method == 'DELETE') {
      expect(assets, isTrue);
      final query = options.uri.queryParameters;
      final kind = [
        'trail',
        'waypoint',
        'summit_log',
      ].singleWhere(query.containsKey);
      photos(
        kind,
        query[kind]!,
      ).removeWhere((photo) => photoAssetId(photo) == asset[1]);
      return _json({});
    }
    final cover = RegExp(r'^/trail/([^/]+)/thumbnail$').firstMatch(path);
    if (cover != null && options.method == 'PATCH') {
      expect(assets, isTrue);
      expect((options.data as Map).keys, ['asset']);
      expect((options.data as Map)['asset'], isNotNull);
      return _json(trail(cover[1]!));
    }
    final trailPath = RegExp(r'^/trail/([^/]+)$').firstMatch(path);
    if (trailPath != null && {'GET', 'POST'}.contains(options.method)) {
      if (options.method == 'POST') {
        expect((options.data as Map).keys, ['thumbnail']);
        expect(assets, isFalse);
      }
      return _json(trail(trailPath[1]!));
    }
    fail('Unexpected request: ${options.method} ${options.uri}');
  }

  void _legacyForm(FormData form, String kind, String id) {
    if (assets) return;
    for (final field in form.fields.where((entry) => entry.key == 'photos-')) {
      photos(kind, id).removeWhere(
        (photo) => Uri.parse(photo).pathSegments.last == field.value,
      );
    }
    for (final file in form.files.where(
      (entry) => _legacyKeys.contains(entry.key),
    )) {
      expect(
        file.key,
        kind == 'trail' && form.fields.any((field) => field.key == 'id')
            ? 'photos+'
            : 'photos',
      );
      uploadedFilenames.add(file.value.filename!);
      fileUploads++;
      final name = 'photo$fileUploads.jpg';
      photos(kind, id).add(name);
      originals['/api/v1/files/${kind == 'trail' ? 'trails' : 'waypoints'}/$id/$name'] =
          [fileUploads, 2, 3];
    }
  }

  @override
  void close({bool force = false}) {}
}

class _ReplayApi extends Api {
  _ReplayApi(this.client);
  final Dio client;
  @override
  Dio build() => client;
}

class _Documents extends PathProviderPlatform {
  _Documents(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

void _seedAccount(Store store, String serverUrl) {
  store.box<UserEntity>().removeAll();
  store.box<UserEntity>().put(
    UserEntity(
      id: _account,
      collectionId: 'users',
      collectionName: 'users',
      actorId: _actor,
      username: 'hiker',
      preferredUsername: 'hiker',
      email: 'hiker@a.example',
      iri: '$serverUrl/hiker',
      serverUrl: serverUrl,
      created: DateTime(2026),
      updated: DateTime(2026),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late PathProviderPlatform previousPaths;
  late File first;
  late File second;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026);
    directory = Directory.systemTemp.createTempSync('photo-api-replay-');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Documents(directory.path);
    configurePhotoDocumentsDirectory(directory.path);
    first = File('${directory.path}/first.jpg')..writeAsBytesSync([1, 2, 3]);
    second = File('${directory.path}/second.jpg')..writeAsBytesSync([4, 5, 6]);
  });
  tearDown(() async {
    PathProviderPlatform.instance = previousPaths;
    await directory.delete(recursive: true);
  });

  Future<
    ({ProviderContainer container, Dio api, _PhotoServer server, Store store})
  >
  harness(
    bool assets, {
    int? capabilityStatus,
    bool useProductionJournal = false,
  }) async {
    final server = _PhotoServer(assets: assets)
      ..capabilityStatus = capabilityStatus;
    final api = Dio(BaseOptions(baseUrl: 'https://a.example/api/v1'))
      ..httpClientAdapter = server;
    final store = await openStore(directory: '${directory.path}/objectbox');
    addTearDown(store.close);
    _seedAccount(store, 'https://a.example');
    final container = ProviderContainer(
      overrides: [
        apiProvider.overrideWith(() => _ReplayApi(api)),
        objectBoxProvider.overrideWithValue(store),
        if (!useProductionJournal)
          photoMutationServiceProvider.overrideWith(
            (_) => PhotoMutationService(api: api, now: () => now),
          ),
      ],
    );
    addTearDown(container.dispose);
    return (container: container, api: api, server: server, store: store);
  }

  for (final waypoint in [false, true]) {
    for (final update in [false, true]) {
      test(
        'interactive ${waypoint ? 'waypoint' : 'route'} '
        '${update ? 'update' : 'create'} does not probe for a legacy marker',
        () async {
          final h = await harness(
            true,
            capabilityStatus: 404,
            useProductionJournal: true,
          );
          const trailId = 'trail0000000009';
          const pointId = 'point0000000009';
          const cover = '/api/v1/files/assets/cover0000000001/cover.jpg';
          final existing = update ? [cover] : <String>[];
          final route = Trail.empty().copyWith(
            id: update ? trailId : '',
            name: 'Route before edit',
            author: _actor,
            photos: existing,
            expand: const TrailExpand(gpxData: _gpx),
          );
          final point = Waypoint(
            id: update ? pointId : '',
            name: 'Waypoint before edit',
            lat: 46,
            lon: 7,
            trail: trailId,
            created: DateTime.utc(2026),
            updated: DateTime.utc(2026),
            photos: existing,
          );
          h.server.trails[trailId] = route.toJson();
          h.server.waypoints[pointId] = point.toJson();
          h.server.photos('trail', trailId).addAll(existing);
          h.server.photos('waypoint', pointId).addAll(existing);

          if (waypoint) {
            final save = h.container.read(waypointSaveProvider.notifier);
            final edited = point.copyWith(
              name: 'Water',
              description: 'At the bend',
              photos: [],
              localPhotos: [first.path],
            );
            final saved = update
                ? await save.updateWaypoint(point, edited, authorId: _actor)
                : await save.create(edited, authorId: _actor, trailId: trailId);
            expect(saved.name, 'Water');
            expect(saved.description, 'At the bend');
            expect(saved.lat, 46);
            expect(saved.trail, trailId);
            expect(saved.photos.single, contains('/files/assets/'));
            expect(saved.photos, isNot(contains(cover)));
          } else {
            final save = h.container.read(trailSaveProvider.notifier);
            final edited = route.copyWith(name: 'Ridge', description: 'Windy');
            final saved = update
                ? await save.updateTrail(
                    route,
                    edited,
                    authorId: _actor,
                    newPhotos: [first],
                    removedPhotoFilenames: [cover],
                    setCover: true,
                    coverPhoto: first.path,
                  )
                : await save.createTrail(
                    edited,
                    authorId: _actor,
                    newPhotos: [first],
                  );
            expect(saved.trail.name, 'Ridge');
            expect(saved.trail.description, 'Windy');
            expect(saved.trail.expand?.gpxData, _gpx);
            expect(saved.trail.photos.single, contains('/files/assets/'));
            expect(saved.trail.photos, isNot(contains(cover)));
            expect(h.server.gpxPayloads.values.single, _gpx);
          }

          final metadata = waypoint
              ? '/api/v1/waypoint${update ? '/$pointId' : ''}'
              : '/api/v1/trail/form${update ? '/$trailId' : ''}';
          final requests = h.server.requests;
          expect(requests.map((r) => (r.method, r.uri.path)), [
            (update ? 'POST' : 'PUT', metadata),
            ('PUT', '/api/v1/assets'),
            if (update) ('DELETE', '/api/v1/assets/cover0000000001'),
            if (update && !waypoint)
              ('PATCH', '/api/v1/trail/$trailId/thumbnail'),
          ]);
          expect(
            requests.expand((r) => r.keys).toSet().intersection(_legacyKeys),
            isEmpty,
          );
          expect(requests.first.keys, isNot(contains('thumbnail')));
          expect(h.server.uploadedFilenames, ['first.jpg']);
        },
      );
    }
  }

  test('explicit legacy capture queue sends both photo files per target before retirement', () async {
    final h = await harness(false, useProductionJournal: true);
    const localId = 'local-10-1';
    const waypointKey = 'local-11-1';
    final trailDir = unsyncedTrailPhotoDir(directory.path, _account, localId);
    final pointDir = unsyncedWaypointPhotoDir(
      directory.path,
      _account,
      localId,
      waypointKey,
    );
    File write(String folder, String name, List<int> bytes) =>
        File('$folder/$name')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes);
    final trailA = write(trailDir, 'route-a.jpg', [10, 11, 12]);
    final trailB = write(trailDir, 'route-b.jpg', [20, 21]);
    final pointA = write(pointDir, 'point-a.jpg', [30, 31, 32]);
    final pointB = write(pointDir, 'point-b.jpg', [40, 41]);
    final capture =
        TrailEntity.fromModel(
            Trail.empty().copyWith(
              id: localId,
              name: 'Legacy capture',
              expand: TrailExpand(
                gpxData: _gpx,
                waypointsViaTrail: [
                  Waypoint(
                    id: '',
                    localKey: waypointKey,
                    lat: 46,
                    lon: 7,
                    created: DateTime.utc(2026),
                    updated: DateTime.utc(2026),
                    localPhotos: [pointA.path, pointB.path],
                  ),
                ],
              ),
            ),
          )
          ..localId = localId
          ..owner = _account
          ..syncState = TrailSyncState.pending
          ..localPhotos = [trailA.path, trailB.path];
    h.store.box<TrailEntity>().put(capture);

    final sync = h.container.read(trailSyncProvider.notifier);
    await sync.drainIfOnline();
    expect(h.server.legacyPayloads.map((p) => (p.path, p.key, p.name)), [
      ('/trail/form', 'photos', 'route-a.jpg'),
      ('/trail/form', 'photos', 'route-b.jpg'),
      ('/waypoint/point0000000001/file', 'photos', 'point-a.jpg'),
      ('/waypoint/point0000000001/file', 'photos', 'point-b.jpg'),
    ]);
    expect(h.server.legacyPayloads.map((p) => p.bytes), [
      [10, 11, 12],
      [20, 21],
      [30, 31, 32],
      [40, 41],
    ]);
    expect(h.server.gpxPayloads['/trail/form'], _gpx);
    expect(
      h.server.requests.map((r) => r.uri.path),
      isNot(contains('/api/v1/assets')),
    );
    expect(h.server.photos('trail', 'trail0000000001'), hasLength(2));
    expect(h.server.photos('waypoint', 'point0000000001'), hasLength(2));
    expect(sync.serverIdForRetired(localId), 'trail0000000001');
    expect(h.store.box<TrailEntity>().get(capture.obxId), isNull);
    expect(Directory(trailDir).existsSync(), isFalse);
  });

  test(
    'standalone retry uses only assets without probing a legacy marker',
    () async {
      final h = await harness(true, capabilityStatus: 404);
      final saved = await h.container
          .read(trailSaveProvider.notifier)
          .createTrail(
            Trail.empty().copyWith(name: 'Standalone hike'),
            authorId: _actor,
            newPhotos: const [],
          );
      final journal = h.container.read(photoMutationServiceProvider);
      final target = PhotoTarget.trail(saved.trail.id);
      h.server.unsupportedAssetStatus = 404;
      final queued = await journal.apply(
        target: target,
        actorId: _actor,
        newPhotos: [first.path],
      );
      expect(queued.pending, isTrue);
      expect(File(queued.pendingPaths.single).readAsBytesSync(), [1, 2, 3]);
      expect(queued.confirmedDeleted, isFalse);

      expect(h.server.requests.map((r) => (r.method, r.uri.path)), [
        ('PUT', '/api/v1/trail/form'),
        ('PUT', '/api/v1/assets'),
        ('GET', '/api/v1/trail/${target.id}'),
      ]);
      h.server.unsupportedAssetStatus = null;
      h.server.requests.clear();
      now = now.add(const Duration(minutes: 1));
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      expect(h.server.requests.map((r) => (r.method, r.uri.path)), [
        ('PUT', '/api/v1/assets'),
      ]);
      expect(h.server.uploadedFilenames, ['first.jpg']);
      expect(await journal.pendingPaths(target, _actor), isEmpty);
      await sync.drainIfOnline();
      expect(h.server.fileUploads, 1);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  test(
    'partial upload replay retries only the uncompleted file prefix',
    () async {
      final h = await harness(true);
      const id = 'trail0000000001';
      h.server.trails[id] = {
        'id': id,
        'name': 'Hike',
        'created': _stamp,
        'updated': _stamp,
      };
      h.server.failAfterFirstFile = true;
      final service = h.container.read(photoMutationServiceProvider);
      final result = await service.apply(
        target: const PhotoTarget.trail(id),
        actorId: _actor,
        newPhotos: [first.path, second.path],
      );
      expect(result.pending, isTrue);
      expect(result.photos, hasLength(1));
      now = now.add(const Duration(minutes: 1));
      final resumed = PhotoMutationService(
        api: h.api,
        now: () => now,
        documentsDirectory: () async => directory,
      );
      await resumed.drain(_actor);
      expect(h.server.photos('trail', id), hasLength(2));
      expect(h.server.photos('trail', id).toSet(), hasLength(2));
      expect(h.server.fileUploads, 2);
      expect(
        h.server.requests
            .where((request) => request.uri.path == '/api/v1/assets')
            .map((request) => request.fileCount),
        [2, 1],
      );
    },
  );

  test('an unsupported Asset dispatch keeps photos while interactive metadata saves', () async {
    final h = await harness(true, capabilityStatus: 404);
    h.server.unsupportedAssetStatus = 404;
    final saved =
        (await h.container
                .read(trailSaveProvider.notifier)
                .createTrail(
                  Trail.empty().copyWith(name: 'Queued hike'),
                  authorId: _actor,
                  newPhotos: [first],
                ))
            .trail;
    expect(h.server.trailCreates, 1);
    expect(h.server.fileUploads, 0);
    expect(saved.photos, isEmpty);
    final jobFiles = directory
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.json'))
        .toList();
    expect(jobFiles, isNotEmpty);
    expect(
      directory
          .listSync(recursive: true)
          .whereType<File>()
          .where(
            (file) =>
                file.path.contains('photo-mutations') &&
                file.path.endsWith('.jpg'),
          ),
      isNotEmpty,
    );
    h.server.unsupportedAssetStatus = null;
    now = now.add(const Duration(minutes: 1));
    await h.container.read(photoMutationServiceProvider).drain(_actor);
    expect(h.server.trailCreates, 1);
    expect(h.server.fileUploads, 1);
    expect(h.server.photos('trail', saved.id), hasLength(1));
    expect(
      h.server.requests
          .expand((request) => request.keys)
          .toSet()
          .intersection(_legacyKeys),
      isEmpty,
    );
  });

  test('switching servers keeps pending Asset photos scoped to their original host', () async {
    final h = await harness(true, capabilityStatus: 503);
    const id = 'trail0000000001';
    h.server.trails[id] = {
      'id': id,
      'name': 'Hike',
      'created': _stamp,
      'updated': _stamp,
    };
    h.server.unsupportedAssetStatus = 404;
    final service = h.container.read(photoMutationServiceProvider);
    expect(
      (await service.apply(
        target: const PhotoTarget.trail(id),
        actorId: _actor,
        newPhotos: [first.path],
      )).pending,
      isTrue,
    );
    h.api.options.baseUrl = 'https://b.example/api/v1';
    _seedAccount(h.store, 'https://b.example');
    h.server.unsupportedAssetStatus = null;
    h.server.requests.clear();
    await service.drain(_actor);
    expect(h.server.fileUploads, 0);
    final other = await service.apply(
      target: const PhotoTarget.trail(id),
      actorId: _actor,
      newPhotos: [second.path],
    );
    expect(other.pending, isFalse);
    expect(
      h.server.requests
          .where((request) => request.fileCount > 0)
          .single
          .uri
          .host,
      'b.example',
    );
    h.api.options.baseUrl = 'https://a.example/api/v1';
    _seedAccount(h.store, 'https://a.example');
    now = now.add(const Duration(minutes: 1));
    await service.drain(_actor);
    final transfers = h.server.requests
        .where((request) => request.fileCount > 0)
        .toList();
    expect(transfers, hasLength(2));
    expect(transfers[0].uri.path, '/api/v1/assets');
    expect(transfers[1].uri.host, 'a.example');
    expect(transfers[1].uri.path, '/api/v1/assets');
    expect(transfers[1].keys.intersection(_legacyKeys), isEmpty);
  });
}
