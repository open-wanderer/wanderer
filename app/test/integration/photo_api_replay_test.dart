import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/tag.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/deferred_photo_session_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/trail_save_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/provider/waypoint/waypoint_provider.dart';
import 'package:wanderer/services/asset_photo_client.dart';
import 'package:wanderer/services/photo_mutation_service.dart';
import 'package:wanderer/services/trail_download_service.dart';
import 'package:wanderer/store/local_photo_store.dart';
import 'package:wanderer/store/photo_queue_upgrade.dart';
import 'package:wanderer/store/app_photo_paths.dart';
import 'package:wanderer/store/local_trail_store.dart';
import 'package:wanderer/provider/toast_provider.dart';

const _actor = 'ccccccccccccccc';
const _account = 'ddddddddddddddd';
const _stamp = '2026-01-01T00:00:00Z';
const _legacyKeys = {'photos', 'photos+', '+photos', 'photos-', '-photos'};
const _gpx =
    '<gpx version="1.1" creator="test"><trk><trkseg>'
    '<trkpt lat="46" lon="7"/></trkseg></trk></gpx>';

typedef _WireFile = ({String key, String name, List<int> bytes});

class _Request {
  _Request(RequestOptions options)
    : method = options.method,
      uri = options.uri,
      fileCount = options.data is FormData
          ? (options.data as FormData).files.length
          : 0,
      target = options.data is FormData
          ? [
              for (final entry in (options.data as FormData).fields)
                if (['trail', 'waypoint'].contains(entry.key)) entry.value,
            ].firstOrNull
          : null,
      uploadKeys = options.data is FormData
          ? [
              for (final entry in (options.data as FormData).fields)
                if (entry.key == 'uploadKeys') entry.value,
            ]
          : const [],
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
  final String? target;
  final List<String> uploadKeys;
  List<String> reuseExactPhoto = const [];
  List<_WireFile> wireFiles = const [];
}

typedef _UploadReceipt = ({
  String target,
  String filename,
  Map<String, dynamic> asset,
});

/// An Asset peer that records the actual HTTP contract, including multipart.
/// HTTP never leaves this adapter; the controller uses a temporary local store.
class _PhotoServer implements HttpClientAdapter {
  int? capabilityStatus;
  final requests = <_Request>[];
  final trails = <String, Map<String, dynamic>>{};
  final trailCovers = <String, String>{};
  final waypoints = <String, Map<String, dynamic>>{};
  final targetPhotos = <String, List<String>>{};
  final originals = <String, List<int>>{};
  final _uploadReceipts = <String, _UploadReceipt>{};
  // A test may script one opted-in new-key response for a target.
  final syntheticNextAssetByTarget = <String, Map<String, dynamic>>{};
  var trailCreates = 0;
  var waypointCreates = 0;
  var fileUploads = 0;
  final uploadedFilenames = <String>[];
  final uploadedBytes = <List<int>>[];
  final gpxPayloads = <String, String>{};
  var failAfterFirstFile = false;
  var dropNextUploadReply = false;
  var dropNextDeleteReply = false;
  var recognizeUploadKeys = true;
  Future<void> Function(_Request)? beforeAssetUpload;
  Future<void> Function()? beforeTrailCreateReply;
  Future<void> Function()? beforeHealthReply;
  int healthStatus = 200;
  bool unreachable = false;
  var failedWaypointWrites = 0;
  int? uploadStatus;
  int? deleteStatus;
  int? coverStatus;
  var waypointDeletes = 0;
  final deletedWaypoints = <String>{};
  var tagCreates = 0;
  var proxyMissing = false;
  var guest = false;
  var guestAssetStatus = 401;
  int? maxFilesPerRequest;
  var emptyUploadErrors = 0;
  String? invalidAssetName;

  Future<({List<_WireFile> files, List<String> reuseExactPhoto})>
  _wireMultipart(FormData form, Stream<Uint8List>? stream) async {
    final wire = latin1.decode(await stream!.expand((chunk) => chunk).toList());
    final parts = wire.split('--${form.boundary}');
    final textField = RegExp(
      r'^\r\ncontent-disposition: form-data; name="([^"]+)"\r\n\r\n(.*)\r\n$',
      caseSensitive: false,
      dotAll: true,
    );
    return (
      files: [
        for (final part in parts)
          if (RegExp(r'name="([^"]+)"; filename="([^"]+)"').firstMatch(part)
              case final match?)
            (
              key: match[1]!,
              name: match[2]!,
              bytes: latin1.encode(
                part.substring(part.indexOf('\r\n\r\n') + 4, part.length - 2),
              ),
            ),
      ],
      reuseExactPhoto: [
        for (final part in parts)
          if (textField.firstMatch(part) case final match?)
            if (match[1] == 'reuseExactPhoto') match[2]!,
      ],
    );
  }

  Iterable<_Request> get assetRequests =>
      requests.where((request) => request.uri.path == '/api/v1/assets');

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

  ResponseBody _json(
    Object value, [
    int status = 200,
    Map<String, List<String>> headers = const {},
  ]) => ResponseBody.fromString(
    jsonEncode(value),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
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
    if (path != '/assets') expect(request.uploadKeys, isEmpty);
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
      if (path == '/assets' &&
          invalidAssetName != null &&
          files.any((file) => file.value.filename == invalidAssetName)) {
        return _json({
          'message': 'Failed to update record',
          'data': {
            'file': {
              'code': 'validation_file_size_limit',
              'message': 'File is too large',
            },
          },
        }, 400);
      }
    }
    expect(
      request.keys.intersection(_legacyKeys),
      isEmpty,
      reason: '${request.method} ${request.uri} sent a legacy photo key',
    );
    if (path == '/capabilities') {
      expect(options.method, 'GET');
      final status = capabilityStatus ?? 200;
      return _json({'assetApi': status == 200}, status);
    }
    if (path == '/health') {
      await beforeHealthReply?.call();
      if (unreachable) throw const SocketException('offline test peer');
      return _json({
        'status': healthStatus == 200 ? 'ok' : 'down',
      }, healthStatus);
    }
    if (path == '/user/$_account') {
      return guest
          ? _json({'message': 'The requested resource was not found.'}, 404)
          : _json({'id': _account});
    }
    if (guest &&
        ((options.method == 'GET' &&
                (path.startsWith('/trail/') ||
                    path.startsWith('/waypoint/'))) ||
            path == '/assets' ||
            path.startsWith('/assets/'))) {
      final status = options.method == 'GET' ? 404 : guestAssetStatus;
      return _json({
        'message': 'The requested resource was not found.',
      }, status);
    }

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
        if (fields['public'] == 'true') 'public': true,
        'created': _stamp,
        'updated': _stamp,
      };
      if (form.files.isNotEmpty) {
        final gpx = (await _wireMultipart(form, requestStream)).files.single;
        expect(gpx.key, 'gpx');
        gpxPayloads[path] = utf8.decode(gpx.bytes);
      }
      await beforeTrailCreateReply?.call();
      return _json(trail(id));
    }
    if (path.startsWith('/trail/form/') && options.method == 'POST') {
      final id = path.split('/').last;
      final form = options.data as FormData;
      final fields = Map.fromEntries(form.fields);
      expect(fields['id'], id);
      trails[id]!['name'] = fields['name'];
      trails[id]!['description'] = fields['description'];
      if (form.files.isNotEmpty) {
        final gpx = (await _wireMultipart(form, requestStream)).files.single;
        expect(gpx.key, 'gpx');
        gpxPayloads[path] = utf8.decode(gpx.bytes);
      }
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
        'lat': body['lat'],
        'lon': body['lon'],
        'name': body['name'],
        'description': body['description'],
        'author': _actor,
        'trail': body['trail'],
        'created': _stamp,
        'updated': _stamp,
      };
      return _json(waypoint(id));
    }
    final point = RegExp(r'^/waypoint/([^/]+)$').firstMatch(path);
    if (point != null && options.method == 'DELETE') {
      waypointDeletes++;
      deletedWaypoints.add(point[1]!);
      return _json({});
    }
    if (point != null && {'POST', 'GET'}.contains(options.method)) {
      if (deletedWaypoints.contains(point[1]))
        return _json({'message': 'The requested resource was not found.'}, 404);
      if (options.method == 'POST') {
        waypoints[point[1]!]!.addAll(
          Map<String, dynamic>.from(options.data as Map),
        );
      }
      return _json(waypoint(point[1]!));
    }
    if (path == '/assets' && options.method == 'PUT') {
      if (emptyUploadErrors > 0) {
        emptyUploadErrors--;
        return _json({'message': 'Failed to create record', 'data': {}}, 400);
      }
      if (uploadStatus != null)
        return _json({
          'message': uploadStatus == 404 ? 'not_found' : 'Try again',
        }, uploadStatus!);
      final form = options.data as FormData;
      final fields = Map.fromEntries(form.fields);
      final kind = [
        'trail',
        'waypoint',
        'summit_log',
      ].singleWhere(fields.containsKey);
      if (kind == 'waypoint' && deletedWaypoints.contains(fields[kind]))
        return _json({'message': 'The requested resource was not found.'}, 404);
      expect(form.files.map((entry) => entry.key).toSet(), {'files'});
      final keys = request.uploadKeys;
      expect(keys, hasLength(form.files.length));
      expect(keys.toSet(), hasLength(keys.length));
      expect(keys, everyElement(matches(r'^[0-9a-f]{32}$')));
      final multipart = await _wireMultipart(form, requestStream);
      final wire = request.wireFiles = multipart.files;
      request.reuseExactPhoto = multipart.reuseExactPhoto;
      final exactReuse =
          multipart.reuseExactPhoto.length == 1 &&
          multipart.reuseExactPhoto.single == 'true';
      expect(
        wire.map((part) => (part.key, part.name)),
        form.files.map((part) => (part.key, part.value.filename)),
      );
      await beforeAssetUpload?.call(request);
      final target = '$kind:${fields[kind]}';
      final links = photos(kind, fields[kind]!);
      final added = <Map<String, dynamic>>[];
      Map<String, dynamic> partial() => {
        if (added.isNotEmpty)
          'detail': {
            'uploadedAssets': added,
            'attachedAssets': added,
            'completedFileCount': added.length,
          },
      };
      for (final (index, file) in form.files.indexed) {
        final filename = file.value.filename!;
        final key = keys[index];
        final receipt = recognizeUploadKeys ? _uploadReceipts[key] : null;
        if (receipt != null &&
            (receipt.target != target ||
                receipt.filename != filename ||
                !links.contains(assetPhotoUrl(receipt.asset)))) {
          return _json({
            'message': 'This upload no longer matches its receipt',
            'code': 'upload_key_conflict',
            ...partial(),
          }, 409);
        }
        final asset =
            receipt?.asset ??
            (exactReuse ? syntheticNextAssetByTarget.remove(target) : null) ??
            _asset();
        if (receipt == null) {
          uploadedFilenames.add(filename);
          uploadedBytes.add(wire[index].bytes);
          links.add(assetPhotoUrl(asset));
          if (recognizeUploadKeys) {
            _uploadReceipts[key] = (
              target: target,
              filename: filename,
              asset: asset,
            );
          }
        }
        added.add(asset);
        if (failAfterFirstFile) {
          failAfterFirstFile = false;
          return _json({'message': 'Upload interrupted', ...partial()}, 503);
        }
      }
      if (dropNextUploadReply) {
        dropNextUploadReply = false;
        throw const SocketException('Connection lost after storing uploads');
      }
      return _json(added);
    }
    final asset = RegExp(r'^/assets/([^/]+)$').firstMatch(path);
    if (asset != null && options.method == 'DELETE') {
      if (deleteStatus != null)
        return _json({'message': 'Try again'}, deleteStatus!);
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
      if (dropNextDeleteReply) {
        dropNextDeleteReply = false;
        throw const SocketException('Connection lost after unlinking photo');
      }
      return _json({});
    }
    final cover = RegExp(r'^/trail/([^/]+)/thumbnail$').firstMatch(path);
    if (cover != null && options.method == 'PATCH') {
      expect((options.data as Map).keys, ['asset']);
      expect((options.data as Map)['asset'], isNotNull);
      if (coverStatus != null) {
        return _json({'message': 'Try again'}, coverStatus!);
      }
      trailCovers[cover[1]!] = (options.data as Map)['asset'] as String;
      return _json(trail(cover[1]!));
    }
    final trailPath = RegExp(r'^/trail/([^/]+)$').firstMatch(path);
    if (trailPath != null && options.method == 'GET') {
      final id = trailPath[1]!;
      if (options.uri.queryParameters['photoInventory'] == 'required') {
        expect(
          options.uri.queryParameters['expand']?.split(','),
          contains('waypoints_via_trail'),
        );
        return _json(
          {
            ...trail(id),
            'expand': {
              'waypoints_via_trail': [
                for (final entry in waypoints.entries)
                  if (entry.value['trail'] == id &&
                      !deletedWaypoints.contains(entry.key))
                    waypoint(entry.key),
              ],
            },
          },
          200,
          {
            'X-Wanderer-Photo-Inventory': ['complete'],
          },
        );
      }
      return _json(trail(id));
    }
    fail('Unexpected request: ${options.method} ${options.uri}');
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

class _ReplayAuth extends Auth {
  @override
  UserEntity? build() => null;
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

  String queuePhoto(String filename, {String localId = 'local-1-1'}) {
    final root = unsyncedTrailPhotoDir(directory.path, _account, localId);
    final file = File('$root/$filename');
    file.parent.createSync(recursive: true);
    if (!file.existsSync()) file.writeAsBytesSync([1, 2, filename.length]);
    return file.path;
  }

  TrailEntity queuedTrail(
    Store store, {
    String id = 'local-1-1',
    String localId = 'local-1-1',
    List<String> photos = const [],
    List<String> picks = const [],
    List<WaypointEntity> points = const [],
  }) {
    final trail = TrailEntity(
      id: id,
      localId: localId,
      owner: _account,
      syncState: TrailSyncState.pending,
      name: 'Queued hike',
      created: DateTime(2026),
      updated: DateTime(2026),
    );
    trail.photos = photos;
    trail.localPhotos = picks;
    trail.waypoints.addAll(points);
    store.box<TrailEntity>().put(trail);
    return trail;
  }

  WaypointEntity pendingPoint(
    String id, {
    List<String> photos = const [],
    List<String> picks = const [],
  }) => WaypointEntity(
    id: id,
    localKey: id.startsWith('local-') ? id : null,
    lat: 46,
    lon: 7,
    author: _actor,
    photos: photos,
    localPhotos: picks,
    created: DateTime(2026),
    updated: DateTime(2026),
  );

  Future<
    ({ProviderContainer container, Dio api, _PhotoServer server, Store store})
  >
  harness({
    int? capabilityStatus,
    bool useProductionJournal = false,
    bool useProductionApi = false,
    bool stubAuth = false,
    Future<void> Function(Object)? onSessionInvalid,
    bool Function(PhotoTarget, String, String)? hasQueuedTarget,
    void Function(PhotoTarget, String, String, List<String>)? cancellationHook,
  }) async {
    final server = _PhotoServer()..capabilityStatus = capabilityStatus;
    final stubApi = Dio(BaseOptions(baseUrl: 'https://a.example/api/v1'))
      ..httpClientAdapter = server;
    late final Dio api;
    final store = await openStore(directory: '${directory.path}/objectbox');
    addTearDown(store.close);
    _seedAccount(store, 'https://a.example');
    final container = ProviderContainer(
      overrides: [
        if (!useProductionApi)
          apiProvider.overrideWith(() => _ReplayApi(stubApi)),
        if (useProductionApi)
          cookieJarProvider.overrideWithValue(
            PersistCookieJar(storage: FileStorage('${directory.path}/cookies')),
          ),
        objectBoxProvider.overrideWithValue(store),
        if (stubAuth) authProvider.overrideWith(() => _ReplayAuth()),
        photoQueueClockProvider.overrideWithValue(() => now),
        if (!useProductionJournal)
          photoMutationServiceProvider.overrideWith(
            (ref) => PhotoMutationService(
              api: api,
              canSend: (base, actor) =>
                  !ref.read(deferredPhotoSessionProvider).blocks(base, actor),
              now: () => now,
              currentAccountId: () => _account,
              sessionEpoch: () => ref.read(apiProvider.notifier).sessionEpoch,
              onSessionInvalid: onSessionInvalid,
              onCancelledSources: cancellationHook,
              hasQueuedTarget: hasQueuedTarget,
            ),
          ),
      ],
    );
    addTearDown(container.dispose);
    if (useProductionApi) {
      container.read(apiProvider.notifier).updateBaseUrl('https://a.example');
    }
    api = container.read(apiProvider)..httpClientAdapter = server;
    return (container: container, api: api, server: server, store: store);
  }

  // Reserve real keyed work without transport, like a session fenced by the
  // deferred-session provider. Recovery tests can then edit the old journal
  // shape or release the fence without reintroducing a fake transport mode.
  Future<PhotoMutationResult> reserve(
    ({ProviderContainer container, Dio api, _PhotoServer server, Store store})
    h, {
    required PhotoTarget target,
    required String actorId,
    List<String> newPhotos = const [],
    List<String> removedPhotos = const [],
    List<String> removedPendingPaths = const [],
  }) async {
    final session = h.container.read(deferredPhotoSessionProvider);
    await session.mark(h.store.box<UserEntity>().getAll().single);
    try {
      return await h.container
          .read(photoMutationServiceProvider)
          .apply(
            target: target,
            actorId: actorId,
            newPhotos: newPhotos,
            removedPhotos: removedPhotos,
            removedPendingPaths: removedPendingPaths,
          );
    } finally {
      await session.clear();
    }
  }

  Future<void> seedResumedCapture(
    ({ProviderContainer container, Dio api, _PhotoServer server, Store store})
    h,
  ) async {
    await upgradePhotoQueue(h.store);
    const trailId = 'trail0000000010';
    const pointId = 'point0000000010';
    h.server.trails[trailId] = {
      'id': trailId,
      'name': 'Pending capture',
      'author': _actor,
      'created': _stamp,
      'updated': _stamp,
    };
    h.server.waypoints[pointId] = {
      'id': pointId,
      'lat': 46.0,
      'lon': 7.0,
      'author': _actor,
      'trail': trailId,
      'created': _stamp,
      'updated': _stamp,
    };
    queuedTrail(
      h.store,
      id: trailId,
      picks: [queuePhoto('trail-pick.jpg')],
      points: [
        pendingPoint(pointId, picks: [queuePhoto('point-pick.jpg')]),
      ],
    );
  }

  List<File> journalFiles() =>
      Directory('${directory.path}/photo-mutations')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.json'))
          .toList();

  Future<TrailEntity> seedFailedOwnedCapture(
    Store store,
    _PhotoServer server,
    TrailSync sync,
  ) async {
    queuedTrail(store, picks: [queuePhoto('owned.jpg')]);
    server.uploadStatus = 503;
    await sync.drainIfOnline();
    final row = store.box<TrailEntity>().getAll().single;
    expect(row.id, 'trail0000000001');
    expect(row.syncState, TrailSyncState.pending);
    expect(server.assetRequests, hasLength(1));
    return row;
  }

  Map<String, dynamic> readJob(File file) =>
      jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

  test(
    'review T2-02: an unrelated waiting upload prevents a shared bypass',
    () async {
      final h = await harness(
        useProductionJournal: true,
        useProductionApi: true,
        stubAuth: true,
      );
      final sync = h.container.read(trailSyncProvider.notifier);
      final row = await seedFailedOwnedCapture(h.store, h.server, sync);
      final old = Trail.fromJson(h.server.trail(row.id));
      final edit = await h.container
          .read(trailSaveProvider.notifier)
          .updateTrail(
            old,
            old.copyWith(name: 'Added an editor pick'),
            authorId: _actor,
            newPhotos: [second],
            removedPhotoFilenames: const [],
          );
      expect(edit.hasPendingPhotos, isTrue);
      final file = journalFiles().single;
      final saved = file.readAsStringSync();
      final job = readJob(file);
      final entries = (job['files'] as List).cast<Map<String, dynamic>>();
      expect(entries.map((entry) => entry['name']), [
        'owned.jpg',
        'second.jpg',
      ]);
      expect(job['attempts'], 2);
      final slot = now.add(const Duration(minutes: 2));
      expect(job['nextAttempt'], slot.toIso8601String());

      h.server.uploadStatus = null;
      h.server.requests.clear();
      now = now.add(const Duration(seconds: 31));
      await sync.retry('local-1-1');
      expect(h.server.requests.map((request) => request.method), ['GET']);
      expect(file.readAsStringSync(), saved);
      expect(
        h.store.box<TrailEntity>().get(row.obxId)!.localPhotos,
        isNotEmpty,
      );

      h.server.requests.clear();
      now = slot.subtract(const Duration(seconds: 1));
      await sync.drainIfOnline();
      expect(h.server.requests, isEmpty);
      expect(file.readAsStringSync(), saved);

      now = slot;
      await sync.drainIfOnline();
      expect(
        h.server.assetRequests.single.uploadKeys,
        entries.map((entry) => entry['uploadKey']),
      );
      expect(h.server.uploadedFilenames, ['owned.jpg', 'second.jpg']);
      expect(h.server.trailCreates, 1);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(file.existsSync(), isFalse);
    },
  );

  for (final (earlySucceeds, releaseRow) in [
    (true, false),
    (false, false),
    (true, true),
  ]) {
    test(
      'review T2-02: early capture upload keeps editor slot (success=$earlySucceeds, orphan=$releaseRow)',
      () async {
        final h = await harness(
          useProductionJournal: true,
          useProductionApi: true,
          stubAuth: true,
        );
        final sync = h.container.read(trailSyncProvider.notifier);
        final row = await seedFailedOwnedCapture(h.store, h.server, sync);
        final source = File(resolveStoredPhotoPath(row.localPhotos.single));
        const removed = '/api/v1/files/assets/asset0000000041/old.jpg';
        const cover = '/api/v1/files/assets/asset0000000042/cover.jpg';
        h.server.photos('trail', row.id).addAll([removed, cover]);
        final old = Trail.fromJson(h.server.trail(row.id));
        h.server.deleteStatus = 503;
        h.server.coverStatus = 503;
        final edit = await h.container
            .read(trailSaveProvider.notifier)
            .updateTrail(
              old,
              old.copyWith(name: 'Independently edited cover and photos'),
              authorId: _actor,
              newPhotos: const [],
              removedPhotoFilenames: [removed],
              setCover: true,
              coverPhoto: cover,
            );
        expect(edit.hasPendingPhotos, isTrue);
        final file = journalFiles().single;
        final before = readJob(file);
        final firstKey = (before['files'] as List).single['uploadKey'];
        final slot = now.add(const Duration(minutes: 2));
        expect(before['attempts'], 2);
        expect(before['nextAttempt'], slot.toIso8601String());
        expect(before['removed'], [removed]);
        expect(before['coverPending'], isTrue);
        expect(before['cover'], cover);

        now = now.add(const Duration(seconds: 31));
        h.server.uploadStatus = earlySucceeds ? null : 503;
        h.server.deleteStatus = null;
        h.server.coverStatus = null;
        h.server.requests.clear();
        await sync.retry('local-1-1');
        expect(h.server.requests.map((r) => (r.method, r.uri.path)), [
          ('GET', '/api/v1/health'),
          ('PUT', '/api/v1/assets'),
        ]);
        expect(h.server.assetRequests.single.uploadKeys, [firstKey]);
        expect(h.server.photos('trail', row.id), contains(removed));
        expect(h.server.trailCovers, isEmpty);
        final after = readJob(file);
        for (final key in [
          'attempts',
          'nextAttempt',
          'removed',
          'cover',
          'coverPending',
        ]) {
          expect(
            after[key],
            before[key],
            reason: 'keep the editor fields and retry slot',
          );
        }
        final retained = h.store.box<TrailEntity>().get(row.obxId)!;
        expect(retained.id, row.id);
        expect(retained.syncState, TrailSyncState.pending);
        expect(retained.syncNextAttemptAt?.toUtc(), slot);
        expect(source.existsSync(), isTrue);
        if (earlySucceeds) {
          expect(h.server.uploadedFilenames, ['owned.jpg']);
          expect(
            retained.localPhotos,
            isEmpty,
            reason: 'the owned receipt was persisted',
          );
        } else {
          expect(h.server.uploadedFilenames, isEmpty);
          expect(retained.localPhotos.map(resolveStoredPhotoPath), [
            source.path,
          ]);
        }
        if (releaseRow) {
          // The row goes away locally, but the server target still exists.
          expect(
            deleteLocalTrailRow(h.store, 'local-1-1', accountId: _account),
            LocalRowDeleteOutcome.removed,
          );
        }

        h.server.requests.clear();
        h.server.uploadStatus = null;
        now = slot.subtract(const Duration(seconds: 1));
        await sync.drainIfOnline();
        expect(h.server.requests, isEmpty);
        expect(file.existsSync(), isTrue);

        now = slot;
        await sync.drainIfOnline();
        expect(h.server.requests.map((r) => (r.method, r.uri.path)), [
          ('GET', '/api/v1/health'),
          if (!earlySucceeds) ('PUT', '/api/v1/assets'),
          ('DELETE', '/api/v1/assets/asset0000000041'),
          ('PATCH', '/api/v1/trail/${row.id}/thumbnail'),
        ]);
        expect(h.server.photos('trail', row.id), isNot(contains(removed)));
        expect(h.server.trailCovers[row.id], 'asset0000000042');
        expect(h.server.uploadedFilenames, ['owned.jpg']);
        expect(h.server.trailCreates, 1);
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
        expect(file.existsSync(), isFalse);
      },
    );
  }

  test(
    'review T2-02: a real 503 on an upload-only Retry still advances backoff',
    () async {
      final h = await harness(useProductionJournal: true);
      final sync = h.container.read(trailSyncProvider.notifier);
      await seedFailedOwnedCapture(h.store, h.server, sync);
      final file = journalFiles().single;
      expect(readJob(file)['attempts'], 1);
      now = now.add(const Duration(seconds: 1));
      await sync.retry('local-1-1');
      final job = readJob(file);
      expect(h.server.assetRequests, hasLength(2));
      expect(job['attempts'], 2);
      expect(
        job['nextAttempt'],
        now.add(const Duration(minutes: 2)).toIso8601String(),
      );
      expect(
        h.store.box<TrailEntity>().getAll().single.syncState,
        TrailSyncState.pending,
      );
    },
  );

  test(
    'upper transport: deferred route and waypoint send only keyed Assets',
    () async {
      final h = await harness(
        capabilityStatus: 404,
        useProductionJournal: true,
      );
      final expected = {
        'route-a.jpg': [10, 11, 12],
        'route-b.jpg': [20, 21],
        'point-a.jpg': [30, 31, 32],
        'point-b.jpg': [40, 41],
      };
      final picks = [
        for (final entry in expected.entries)
          (File(queuePhoto(entry.key))..writeAsBytesSync(entry.value)).path,
      ];
      queuedTrail(
        h.store,
        picks: picks.take(2).toList(),
        points: [pendingPoint('local-3-1', picks: picks.skip(2).toList())],
      );
      await h.container.read(trailSyncProvider.notifier).drainIfOnline();
      expect(h.server.uploadedFilenames, [
        'route-a.jpg',
        'route-b.jpg',
        'point-a.jpg',
        'point-b.jpg',
      ]);
      expect(h.server.uploadedBytes, expected.values.toList());
      expect(
        h.server.photos('trail', 'trail0000000001').first,
        '/api/v1/files/assets/asset0000000001/photo1.jpg',
      );
      expect(h.server.assetRequests.map((r) => r.uploadKeys.length), [2, 2]);
      expect(h.server.requests.map((r) => r.uri.path), [
        '/api/v1/health',
        '/api/v1/trail/form',
        '/api/v1/assets',
        '/api/v1/waypoint',
        '/api/v1/assets',
      ]);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  test(
    'upper transport: JSON not_found preserves capture originals and journals',
    () async {
      final h = await harness(
        capabilityStatus: 404,
        useProductionJournal: true,
      );
      await seedResumedCapture(h);
      h.server.uploadStatus = 404;
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      final row = h.store.box<TrailEntity>().getAll().single;
      expect(row.id, 'trail0000000010');
      expect(row.waypoints.single.id, 'point0000000010');
      final sources = [...row.localPhotos, ...row.waypoints.single.localPhotos];
      expect(
        sources
            .map(resolveStoredPhotoPath)
            .map((path) => File(path).existsSync()),
        [true, true],
      );
      expect(journalFiles(), hasLength(2));
      expect(
        h.server.requests.map((r) => r.uri.path),
        isNot(contains('/api/v1/capabilities')),
      );
      h.server.uploadStatus = null;
      await sync.retry('local-1-1');
      expect(h.server.uploadedFilenames, ['trail-pick.jpg', 'point-pick.jpg']);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  test(
    'upper F1: real 503, selected retry only, others wait 31 seconds',
    () async {
      final h = await harness(useProductionJournal: true);
      final sync = h.container.read(trailSyncProvider.notifier);
      queuedTrail(
        h.store,
        picks: [queuePhoto('selected-route.jpg')],
        points: [
          pendingPoint('local-3-1', picks: [queuePhoto('selected-point.jpg')]),
        ],
      );
      queuedTrail(
        h.store,
        id: 'local-1-2',
        localId: 'local-1-2',
        picks: [queuePhoto('other-route.jpg', localId: 'local-1-2')],
      );
      h.server.uploadStatus = 503;
      await sync.drainIfOnline();
      final failed = h.server.assetRequests.toList();
      expect(failed, hasLength(3));
      final journal = journalFiles();
      expect(journal, hasLength(3));
      for (final file in journal) {
        final job = jsonDecode(file.readAsStringSync()) as Map;
        expect(job['attempts'], 1);
        expect(
          DateTime.parse(job['nextAttempt'] as String),
          now.add(const Duration(seconds: 30)),
        );
      }
      h.server.uploadStatus = null;
      await sync.drainIfOnline();
      expect(h.server.assetRequests, hasLength(3));
      await sync.retry('local-1-1');
      expect(
        h.server.assetRequests.skip(3).map((r) => r.target),
        unorderedEquals(['trail0000000001', 'point0000000001']),
      );
      expect(h.server.uploadedFilenames, [
        'selected-route.jpg',
        'selected-point.jpg',
      ]);
      expect(h.server.trailCreates, 2);
      expect(h.server.waypointCreates, 1);
      expect(h.store.box<TrailEntity>().getAll().single.localId, 'local-1-2');
      now = now.add(const Duration(seconds: 31));
      await sync.drainIfOnline();
      expect(h.server.uploadedFilenames, [
        'selected-route.jpg',
        'selected-point.jpg',
        'other-route.jpg',
      ]);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  test(
    'upper F1: offline Retry leaves failed row and journal budget untouched',
    () async {
      final h = await harness();
      final sync = h.container.read(trailSyncProvider.notifier);
      queuedTrail(h.store, picks: [queuePhoto('failed.jpg')]);
      h.server.uploadStatus = 503;
      await sync.drainIfOnline();
      final row = h.store.box<TrailEntity>().getAll().single
        ..syncState = TrailSyncState.failed
        ..syncAttempts = 4;
      h.store.box<TrailEntity>().put(row);
      final file = journalFiles().single;
      final saved = file.readAsStringSync();
      h.server.unreachable = true;
      await sync.retry('local-1-1');
      expect(
        h.store.box<TrailEntity>().get(row.obxId)!.syncState,
        TrailSyncState.failed,
      );
      expect(h.store.box<TrailEntity>().get(row.obxId)!.syncAttempts, 4);
      expect(file.readAsStringSync(), saved);
      expect(h.server.assetRequests, hasLength(1));
      h.server.unreachable = false;
      h.server.uploadStatus = null;
      await sync.drainIfOnline();
      expect(h.server.assetRequests, hasLength(1));
      await sync.retry('local-1-1');
      expect(h.server.uploadedFilenames, ['failed.jpg']);
    },
  );

  test('upper F1: a Retry stops belonging to the session while health is in flight', () async {
    final h = await harness(
      useProductionApi: true,
      useProductionJournal: true,
      stubAuth: true,
    );
    final sync = h.container.read(trailSyncProvider.notifier);
    queuedTrail(h.store, picks: [queuePhoto('session.jpg')]);
    h.server.uploadStatus = 503;
    await sync.drainIfOnline();
    final journal = journalFiles().single;
    final saved = journal.readAsStringSync();
    final orphan = File('${journal.parent.path}/orphan.jpg.part')
      ..writeAsStringSync('still in old scope');
    h.server.uploadStatus = null;
    h.server.beforeHealthReply = () async {
      h.server.beforeHealthReply = null;
      h.container.read(apiProvider.notifier).renewSession();
    };
    h.container.read(onlineStatusProvider.notifier).markOffline();
    h.server.requests.clear();
    await sync.retry('local-1-1');
    expect(h.server.requests.map((r) => r.uri.path), ['/api/v1/health']);
    expect(h.container.read(onlineStatusProvider), isFalse);
    expect(journal.readAsStringSync(), saved);
    expect(orphan.existsSync(), isTrue);
    await sync.drainIfOnline();
    expect(h.server.assetRequests, isEmpty);
    expect(orphan.existsSync(), isFalse);
    now = now.add(const Duration(seconds: 31));
    await sync.drainIfOnline();
    expect(h.server.uploadedFilenames, ['session.jpg']);
  });

  for (final ownPicks in [true, false]) {
    test(
      'upper F1/F2: a foreign capture receipt for a matching target is not owned (picks=$ownPicks)',
      () async {
        final h = await harness(useProductionJournal: true);
        await seedResumedCapture(h);
        final row = h.store.box<TrailEntity>().getAll().single;
        if (!ownPicks) row.localPhotos = [];
        final point = row.waypoints.single..localPhotos = [];
        h.store.box<WaypointEntity>().put(point);
        h.store.box<TrailEntity>().put(row);
        final foreignDir = unsyncedTrailPhotoDir(
          directory.path,
          'eeeeeeeeeeeeeee',
          'local-7-1',
        );
        final foreign = File('$foreignDir/foreign.jpg')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync([99]);
        await reserve(
          h,
          target: PhotoTarget.trail(row.id),
          actorId: _actor,
          newPhotos: [foreign.path],
        );
        final file = journalFiles().single;
        final saved = file.readAsStringSync();
        h.server.requests.clear();
        final sync = h.container.read(trailSyncProvider.notifier);
        await sync.retry('local-1-1');
        expect(h.server.assetRequests, isEmpty);
        expect(file.readAsStringSync(), saved);
        expect(foreign.readAsBytesSync(), [99]);
        final current = h.store.box<TrailEntity>().get(row.obxId);
        if (ownPicks) {
          expect(current?.localPhotos.map(resolveStoredPhotoPath), [
            queuePhoto('trail-pick.jpg'),
          ]);
        } else {
          expect(current, isNull);
          await sync.drainIfOnline();
          expect(h.server.assetRequests, isEmpty);
        }
      },
    );
  }

  test(
    'upper F2: create stamp must not journal the previous route selection',
    () async {
      final h = await harness(useProductionJournal: true);
      final old = queuePhoto('old-route.jpg');
      final replacement = queuePhoto('fresh-route.jpg');
      final capture = queuedTrail(h.store, picks: [old]);
      h.server.beforeTrailCreateReply = () async {
        expect(
          updateLocalTrail(
            h.store,
            trail: capture.toModel(),
            localId: 'local-1-1',
            trailLocalPhotos: [replacement],
            waypointLocalPhotosByKey: const {},
          ),
          LocalUpdateOutcome.updated,
        );
        expect(File(old).existsSync(), isTrue);
      };
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      await sync.drainIfOnline();
      expect(h.server.uploadedFilenames, ['fresh-route.jpg']);
      expect(h.server.trailCreates, 1);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  test(
    'upper F2: retirement preserves late accepted route and waypoint picks',
    () async {
      final h = await harness(useProductionJournal: true);
      final oldRoute = queuePhoto('initial-route.jpg');
      final oldPoint = queuePhoto('initial-point.jpg');
      final nextRoute = queuePhoto('late-route.jpg');
      final nextPoint = queuePhoto('late-point.jpg');
      final capture = queuedTrail(
        h.store,
        picks: [oldRoute],
        points: [
          pendingPoint('local-5-1', picks: [oldPoint]),
        ],
      )..savedByUserIds = [_account];
      h.store.box<TrailEntity>().put(capture);
      h.server.beforeAssetUpload = (request) async {
        if (!request.target!.startsWith('point')) return;
        h.server.beforeAssetUpload = null;
        final row = h.store.box<TrailEntity>().get(capture.obxId)!;
        expect(row.id, 'trail0000000001');
        expect(
          row.localPhotos,
          isEmpty,
          reason: 'Route receipt was committed first',
        );
        expect(row.waypoints.single.id, request.target);
        expect(File(oldPoint).existsSync(), isTrue);
        row.localPhotos = [nextRoute];
        final point = row.waypoints.single..localPhotos = [oldPoint, nextPoint];
        h.store.box<WaypointEntity>().put(point);
        h.store.box<TrailEntity>().put(row);
      };
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      final owed = h.store.box<TrailEntity>().get(capture.obxId)!;
      expect(owed.localId, 'local-1-1');
      expect(owed.localPhotos.map(resolveStoredPhotoPath), [nextRoute]);
      expect(owed.waypoints.single.localPhotos.map(resolveStoredPhotoPath), [
        nextPoint,
      ]);
      expect(
        File(nextRoute).existsSync() && File(nextPoint).existsSync(),
        isTrue,
      );
      expect(h.server.uploadedFilenames, [
        'initial-route.jpg',
        'initial-point.jpg',
      ]);
      await sync.drainIfOnline();
      expect(h.server.uploadedFilenames, [
        'initial-route.jpg',
        'initial-point.jpg',
        'late-route.jpg',
        'late-point.jpg',
      ]);
      expect(h.server.trailCreates, 1);
      expect(h.server.waypointCreates, 1);
      expect(
        h.store.box<TrailEntity>().get(capture.obxId)!.syncState,
        TrailSyncState.synced,
      );
    },
  );

  test(
    'upper F2: an unstamped live child defers retirement of the capture',
    () async {
      final h = await harness();
      final capture = queuedTrail(h.store, picks: [queuePhoto('route.jpg')]);
      h.server.beforeAssetUpload = (_) async {
        h.server.beforeAssetUpload = null;
        final row = h.store.box<TrailEntity>().get(capture.obxId)!;
        row.waypoints.add(pendingPoint('local-3-1'));
        h.store.box<TrailEntity>().put(row);
      };
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      expect(
        h.store.box<TrailEntity>().get(capture.obxId)!.localId,
        'local-1-1',
      );
      await sync.drainIfOnline();
      expect(h.server.trailCreates, 1);
      expect(h.server.waypointCreates, 1);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  test(
    'upper F2: managed same-name replacements have distinct paths',
    () async {
      final root = unsyncedTrailPhotoDir(directory.path, _account, 'local-1-1');
      final pick = File('${directory.path}/picker/camera.jpg');
      pick.parent.createSync();
      pick.writeAsBytesSync([1]);
      final initial = await reconcileLocalPhotos(
        dir: root,
        desiredPaths: [pick.path],
      );
      await reconcileLocalPhotos(dir: root, desiredPaths: []);
      pick.writeAsBytesSync([2]);
      final replacement = await reconcileLocalPhotos(
        dir: root,
        desiredPaths: [pick.path],
      );
      expect(replacement.paths.single, isNot(initial.paths.single));
      expect(
        File(replacement.paths.single).uri.pathSegments.last,
        'camera.jpg',
      );
      expect(File(replacement.paths.single).readAsBytesSync(), [2]);
      final other = await reconcileLocalPhotos(
        dir: root,
        desiredPaths: [replacement.paths.single, pick.path],
        removeStale: false,
      );
      expect(other.paths.toSet(), hasLength(2));
      final h = await harness(useProductionJournal: true);
      queuedTrail(h.store, picks: other.paths);
      await h.container.read(trailSyncProvider.notifier).drainIfOnline();
      expect(h.server.uploadedFilenames, ['camera.jpg', 'camera.jpg']);
      expect(h.server.uploadedBytes, [
        [2],
        [2],
      ]);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  test('upper F2: an owned pending receipt arriving after the route step keeps the row', () async {
    final h = await harness(useProductionJournal: true);
    final journal = h.container.read(photoMutationServiceProvider);
    final capture = queuedTrail(
      h.store,
      points: [
        pendingPoint('local-3-1', picks: [queuePhoto('point.jpg')]),
      ],
    );
    final owed = queuePhoto('receipt.jpg');
    h.server.beforeAssetUpload = (request) async {
      h.server.beforeAssetUpload = null;
      final id = h.store.box<TrailEntity>().get(capture.obxId)!.id;
      expect(id, 'trail0000000001');
      h.server.uploadStatus = 503;
      try {
        final receipt = await journal.apply(
          target: PhotoTarget.trail(id),
          actorId: _actor,
          newPhotos: [owed],
        );
        expect(receipt.pending, isTrue);
      } finally {
        h.server.uploadStatus = null;
      }
    };
    final sync = h.container.read(trailSyncProvider.notifier);
    await sync.drainIfOnline();
    expect(h.store.box<TrailEntity>().get(capture.obxId)!.localId, 'local-1-1');
    expect(journalFiles(), hasLength(1));
    expect(File(owed).existsSync(), isTrue);
    await sync.retry('local-1-1');
    expect(h.server.uploadedFilenames, ['point.jpg', 'receipt.jpg']);
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
  });

  test('upper R1: no work means no probe', () async {
    final h = await harness(
      useProductionApi: true,
      useProductionJournal: true,
      stubAuth: true,
    );
    final sync = h.container.read(trailSyncProvider.notifier);
    await sync.drainIfOnline();
    expect(h.server.requests, isEmpty);
  });

  test('upper R1: health 503 must not announce reconnect', () async {
    final h = await harness(
      useProductionApi: true,
      useProductionJournal: true,
      stubAuth: true,
    );
    final sync = h.container.read(trailSyncProvider.notifier);
    queuedTrail(h.store, picks: [queuePhoto('later.jpg')]);
    h.server.healthStatus = 503;
    h.container.read(onlineStatusProvider.notifier).markOffline();
    final transitions = <bool>[];
    h.container.listen(
      onlineStatusProvider,
      (_, next) => transitions.add(next),
    );
    h.server.requests.clear();
    await sync.drainIfOnline();
    expect(transitions, isEmpty);
    expect(h.server.requests.map((r) => r.uri.path), ['/api/v1/health']);
    expect(h.store.box<TrailEntity>().getAll().single.syncAttempts, 0);
  });

  test('upper R1: offline due standalone keeps exact journal and sweeps only orphan parts', () async {
    final h = await harness(useProductionJournal: true);
    final journal = h.container.read(photoMutationServiceProvider);
    const id = 'trail0000000010';
    h.server.trails[id] = {
      'id': id,
      'name': 'Standalone',
      'author': _actor,
      'created': _stamp,
      'updated': _stamp,
    };
    h.server.uploadStatus = 503;
    await journal.apply(
      target: const PhotoTarget.trail(id),
      actorId: _actor,
      newPhotos: [first.path],
    );
    final file = journalFiles().single;
    final job = jsonDecode(file.readAsStringSync()) as Map;
    job['nextAttempt'] = '2025-01-01T00:00:00.000Z';
    final copyPath = resolveStoredPhotoPath(
      ((job['files'] as List).single as Map)['path'] as String,
    );
    file.writeAsStringSync(jsonEncode(job));
    final saved = file.readAsStringSync();
    final kept = File('$copyPath.part')..writeAsStringSync('reserved');
    final orphan = File('${file.parent.path}/orphan.jpg.part')
      ..writeAsStringSync('orphaned');
    final unrelated = File('${file.parent.path}/unrelated.txt')
      ..writeAsStringSync('not a journal copy');
    final otherScope = File(
      '${file.parent.parent.path}/elsewhere/orphan.jpg.part',
    );
    otherScope.parent.createSync();
    otherScope.writeAsStringSync('not our scope');
    h.server.healthStatus = 503;
    h.server.requests.clear();
    await h.container.read(trailSyncProvider.notifier).drainIfOnline();
    expect(h.server.requests.map((r) => r.uri.path), ['/api/v1/health']);
    expect(file.readAsStringSync(), saved);
    expect(File(copyPath).existsSync() && kept.existsSync(), isTrue);
    expect(orphan.existsSync(), isFalse);
    expect(otherScope.existsSync() && unrelated.existsSync(), isTrue);
  });

  test('upper R1: backoff-only scope still sweeps without a probe or journal write', () async {
    final h = await harness();
    final journal = h.container.read(photoMutationServiceProvider);
    h.server.uploadStatus = 503;
    await journal.apply(
      target: const PhotoTarget.trail('trail0000000010'),
      actorId: _actor,
      newPhotos: [first.path],
    );
    final file = journalFiles().single;
    final saved = file.readAsStringSync();
    final orphan = File('${file.parent.path}/orphan.jpg.part')
      ..writeAsStringSync('orphaned');
    // A read-only scan must not upgrade older entries while also observing
    // the future deadline. `_read` upgrades and writes that format.
    final job = jsonDecode(saved) as Map;
    ((job['files'] as List).single as Map).remove('uploadKey');
    file.writeAsStringSync(jsonEncode(job));
    final legacy = file.readAsStringSync();
    h.server.requests.clear();
    await h.container.read(trailSyncProvider.notifier).drainIfOnline();
    expect(h.server.requests, isEmpty);
    expect(file.readAsStringSync(), legacy);
    expect(orphan.existsSync(), isFalse);
  });

  test('upper R1: the online sweep reclaims orphans even when the last journal retires', () async {
    final h = await harness(useProductionJournal: true);
    final sync = h.container.read(trailSyncProvider.notifier);
    queuedTrail(h.store, picks: [queuePhoto('last.jpg')]);
    h.server.uploadStatus = 503;
    await sync.drainIfOnline();
    final journal = journalFiles().single;
    final orphan = File('${journal.parent.path}/orphan.jpg.part')
      ..writeAsBytesSync([99]);
    h.server.uploadStatus = null;
    h.server.requests.clear();
    await sync.retry('local-1-1');
    expect(h.server.requests.map((r) => r.uri.path), [
      '/api/v1/health',
      '/api/v1/assets',
    ]);
    expect(h.server.uploadedFilenames, ['last.jpg']);
    expect(journal.existsSync(), isFalse);
    expect(orphan.existsSync(), isFalse);
  });

  for (final waypoint in [false, true]) {
    for (final update in [false, true]) {
      test(
        'interactive ${waypoint ? 'waypoint' : 'route'} '
        '${update ? 'update' : 'create'} does not probe for a legacy marker',
        () async {
          final h = await harness(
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

  test(
    'standalone retry uses only assets without probing a legacy marker',
    () async {
      final h = await harness(
        capabilityStatus: 404,
        useProductionJournal: true,
      );
      final saved = await h.container
          .read(trailSaveProvider.notifier)
          .createTrail(
            Trail.empty().copyWith(name: 'Standalone hike'),
            authorId: _actor,
            newPhotos: const [],
          );
      final journal = h.container.read(photoMutationServiceProvider);
      final target = PhotoTarget.trail(saved.trail.id);
      h.server.uploadStatus = 404;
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
      h.server.uploadStatus = null;
      h.server.requests.clear();
      now = now.add(const Duration(minutes: 1));
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      expect(h.server.requests.map((r) => (r.method, r.uri.path)), [
        ('GET', '/api/v1/health'),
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
    'Asset contract replay: create, edit, remove, cover and waypoint',
    () async {
      final h = await harness();
      final save = h.container.read(trailSaveProvider.notifier);
      final created = (await save.createTrail(
        Trail.empty().copyWith(name: 'Recorded hike'),
        authorId: _actor,
        newPhotos: [first],
      )).trail;
      expect(created.photos, hasLength(1));
      final original = created.photos.single;
      final updated = (await save.updateTrail(
        created,
        created.copyWith(name: 'Edited hike'),
        authorId: _actor,
        newPhotos: [second],
        removedPhotoFilenames: [original],
      )).trail;
      expect(updated.photos, hasLength(1));
      expect(updated.photos, isNot(contains(original)));
      final service = h.container.read(photoMutationServiceProvider);
      final covered = await service.apply(
        target: PhotoTarget.trail(created.id),
        actorId: _actor,
        existingPhotos: updated.photos,
        coverPhoto: updated.photos.single,
        setCover: true,
      );
      expect(covered.pending, isFalse);
      final pointSave = h.container.read(waypointSaveProvider.notifier);
      final point = await pointSave.create(
        Waypoint(
          id: '',
          lat: 46,
          lon: 7,
          created: DateTime(2026),
          updated: DateTime(2026),
          localPhotos: [first.path],
        ),
        authorId: _actor,
        trailId: created.id,
      );
      expect(point.photos, hasLength(1));
      final editedPoint = await pointSave.updateWaypoint(
        point,
        point.copyWith(photos: [], localPhotos: [second.path]),
        authorId: _actor,
      );
      expect(editedPoint.photos, hasLength(1));
      expect(editedPoint.photos, isNot(contains(point.photos.single)));
      expect(h.server.trailCreates, 1);
      expect(h.server.waypointCreates, 1);
      final paths = h.server.requests.map(
        (request) => '${request.method} ${request.uri.path}',
      );
      expect(paths, contains('PUT /api/v1/trail/form'));
      expect(paths, contains('POST /api/v1/trail/form/${created.id}'));
      expect(paths, contains('PUT /api/v1/waypoint'));
      expect(paths, contains('POST /api/v1/waypoint/${point.id}'));
      expect(paths.where((path) => path == 'PUT /api/v1/assets'), hasLength(4));
      expect(
        paths.where((path) => path.startsWith('DELETE /api/v1/assets/')),
        hasLength(2),
      );
      expect(paths, contains('PATCH /api/v1/trail/${created.id}/thumbnail'));
      expect(
        h.server.requests
            .expand((request) => request.keys)
            .toSet()
            .intersection(_legacyKeys),
        isEmpty,
      );
    },
  );

  test(
    'partial upload replay retries only the uncompleted file prefix',
    () async {
      final h = await harness();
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

  test('unsupported Asset JSON stub keeps photos while metadata saves; recovery drains them', () async {
    final h = await harness(capabilityStatus: 503, useProductionJournal: true);
    h.server.uploadStatus = 404;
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
    h.server.uploadStatus = null;
    now = now.add(const Duration(seconds: 31));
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

  test('switching servers keeps pending Asset photos scoped', () async {
    final h = await harness(capabilityStatus: 503);
    const id = 'trail0000000001';
    h.server.trails[id] = {
      'id': id,
      'name': 'Hike',
      'created': _stamp,
      'updated': _stamp,
    };
    h.server.uploadStatus = 503;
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
    h.server.uploadStatus = null;
    await service.drain(_actor);
    expect(h.server.fileUploads, 0);
    h.server.requests.clear();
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
    now = now.add(const Duration(seconds: 31));
    await service.drain(_actor);
    final transfers = h.server.requests
        .where((request) => request.fileCount > 0)
        .toList();
    expect(transfers, hasLength(2));
    expect(transfers[0].uri.path, '/api/v1/assets');
    expect(transfers[0].uri.host, 'b.example');
    expect(transfers[0].keys.intersection(_legacyKeys), isEmpty);
    expect(transfers[1].uri.host, 'a.example');
    expect(transfers[1].uri.path, '/api/v1/assets');
    expect(transfers[1].keys.intersection(_legacyKeys), isEmpty);
  });

  test('Asset offline drain sends trail and waypoint photos', () async {
    final h = await harness();
    final point = WaypointEntity(
      id: 'local-2-1',
      localKey: 'local-2-1',
      lat: 46,
      lon: 7,
      author: _actor,
      created: DateTime(2026),
      updated: DateTime(2026),
      localPhotos: [queuePhoto('second.jpg')],
    );
    h.store.box<WaypointEntity>().put(point);
    final queued = TrailEntity(
      id: 'local-1-1',
      localId: 'local-1-1',
      owner: _account,
      syncState: TrailSyncState.pending,
      name: 'Offline hike',
      created: DateTime(2026),
      updated: DateTime(2026),
    );
    queued.localPhotos = [queuePhoto('first.jpg')];
    queued.waypoints.add(point);
    h.store.box<TrailEntity>().put(queued);
    await h.container.read(trailSyncProvider.notifier).drainIfOnline();
    expect(h.server.trailCreates, 1);
    expect(h.server.waypointCreates, 1);
    expect(h.server.fileUploads, 2);
    expect(h.server.photos('trail', h.server.trails.keys.single), hasLength(1));
    expect(
      h.server.photos('waypoint', h.server.waypoints.keys.single),
      hasLength(1),
    );
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    final uploads = h.server.requests
        .where((request) => request.fileCount > 0)
        .toList();
    expect(uploads.map((request) => request.uri.path), [
      '/api/v1/assets',
      '/api/v1/assets',
    ]);
    expect(uploads[0].keys, contains('trail'));
    expect(uploads[1].keys, contains('waypoint'));
  });

  test(
    'a trail queued before a server upgrade drains only through assets',
    () async {
      final h = await harness(capabilityStatus: 404);
      final point = WaypointEntity(
        id: 'local-2-1',
        localKey: 'local-2-1',
        lat: 46,
        lon: 7,
        author: _actor,
        created: DateTime(2026),
        updated: DateTime(2026),
        localPhotos: [queuePhoto('second.jpg')],
      );
      h.store.box<WaypointEntity>().put(point);
      final queued = TrailEntity(
        id: 'local-1-1',
        localId: 'local-1-1',
        owner: _account,
        syncState: TrailSyncState.pending,
        name: 'Upgrade hike',
        created: DateTime(2026),
        updated: DateTime(2026),
      );
      queued.localPhotos = [queuePhoto('first.jpg')];
      queued.waypoints.add(point);
      h.store.box<TrailEntity>().put(queued);
      expect(h.server.trailCreates, 0);
      expect(h.server.waypointCreates, 0);

      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      await sync.drainIfOnline();
      expect(h.server.trailCreates, 1);
      expect(h.server.waypointCreates, 1);
      expect(h.server.fileUploads, 2);
      expect(
        h.server.photos('trail', h.server.trails.keys.single),
        hasLength(1),
      );
      expect(
        h.server.photos('waypoint', h.server.waypoints.keys.single),
        hasLength(1),
      );
      final transfers = h.server.requests
          .where((request) => request.fileCount > 0)
          .toList();
      expect(transfers.map((request) => request.uri.path), [
        '/api/v1/assets',
        '/api/v1/assets',
      ]);
      expect(transfers[0].keys, {
        'trail',
        'files',
        'uploadKeys',
        'reuseExactPhoto',
      });
      expect(transfers[1].keys, {
        'waypoint',
        'files',
        'uploadKeys',
        'reuseExactPhoto',
      });
      expect(
        h.server.requests
            .expand((request) => request.keys)
            .toSet()
            .intersection(_legacyKeys),
        isEmpty,
      );
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );
  test('Asset resumed drain never uploads server references', () async {
    final h = await harness();
    h.server.failedWaypointWrites = 1;
    queuedTrail(
      h.store,
      picks: [queuePhoto('trail.jpg')],
      points: [pendingPoint('local-2-1'), pendingPoint('local-2-2')],
    );
    final sync = h.container.read(trailSyncProvider.notifier);
    await sync.drainIfOnline();
    final remaining = h.store.box<TrailEntity>().getAll().single;
    expect(remaining.localPhotos, isEmpty);
    expect(remaining.photos, hasLength(1));
    expect(h.server.fileUploads, 1);
    await sync.retry('local-1-1');
    expect(h.server.trailCreates, 1);
    expect(h.server.waypointCreates, 2);
    expect(h.server.fileUploads, 1);
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
  });

  test(
    'Asset older acknowledged rows do not upload their copies again',
    () async {
      final h = await harness();
      const id = 'trail0000000010';
      h.server.trails[id] = {
        'id': id,
        'name': 'Older hike',
        'author': _actor,
        'created': _stamp,
        'updated': _stamp,
      };
      queuedTrail(
        h.store,
        id: id,
        photos: ['sent.jpg'],
        picks: [queuePhoto('sent.jpg')],
        points: [
          pendingPoint(
            'point0000000010',
            photos: ['sent-point.jpg'],
            picks: [queuePhoto('sent-point.jpg')],
          ),
          pendingPoint('local-2-1'),
        ],
      );
      await h.container.read(trailSyncProvider.notifier).drainIfOnline();
      expect(h.server.fileUploads, 0);
      expect(h.server.trailCreates, 0);
      expect(h.server.waypointCreates, 1);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(await upgradePhotoQueue(h.store), isFalse);
    },
  );

  test(
    'queue receipt upgrade runs once and keeps an unconfirmed waypoint pick',
    () async {
      final h = await harness();
      const id = 'trail0000000010';
      final pending = pendingPoint(
        'point0000000010',
        picks: [queuePhoto('pending.jpg')],
      );
      final cached = File('${directory.path}/library/$id/point.jpg');
      cached.parent.createSync(recursive: true);
      cached.writeAsBytesSync([4, 5, 6]);
      final confirmed = pendingPoint(
        'point0000000020',
        photos: ['sent.jpg'],
        picks: [cached.path],
      );
      queuedTrail(
        h.store,
        id: id,
        picks: [queuePhoto('sent.jpg')],
        points: [pending, confirmed],
      );
      expect(await upgradePhotoQueue(h.store), isTrue);
      final point = h.store.box<WaypointEntity>().get(pending.obxId)!;
      expect(point.localPhotos, [queuePhoto('pending.jpg')]);
      final old = h.store.box<WaypointEntity>().get(confirmed.obxId)!;
      expect(old.localPhotos, isEmpty);
      expect(old.downloadedPhotos.map(resolveStoredPhotoPath), [cached.path]);
      final trail = h.store.box<TrailEntity>().getAll().single;
      trail.localPhotos = [queuePhoto('new.jpg')];
      h.store.box<TrailEntity>().put(trail);
      expect(await upgradePhotoQueue(h.store), isFalse);
      expect(
        h.store.box<TrailEntity>().getAll().single.localPhotos,
        isNotEmpty,
      );
    },
  );

  test('pending photo passes create each tag once and retain backoff without progress', () async {
    final h = await harness();
    h.server.uploadStatus = 503;
    final trail = queuedTrail(h.store, picks: [queuePhoto('pending.jpg')]);
    trail.tagsJson = encodeTrailTags([const Tag(name: 'Nature')]);
    h.store.box<TrailEntity>().put(trail);
    final sync = h.container.read(trailSyncProvider.notifier);
    await sync.drainIfOnline();
    var pending = h.store.box<TrailEntity>().getAll().single;
    expect(jsonDecode(pending.tagsJson!)[0]['id'], isNotEmpty);
    expect(
      pending.syncNextAttemptAt?.toUtc(),
      now.add(const Duration(seconds: 30)),
    );
    final requestCount = h.server.requests.length;
    await sync.drainIfOnline();
    expect(h.server.requests.length, requestCount);
    now = now.add(const Duration(seconds: 31));
    await sync.drainIfOnline();
    pending = h.store.box<TrailEntity>().getAll().single;
    expect(pending.syncAttempts, 1);
    expect(
      pending.syncNextAttemptAt?.toUtc(),
      now.add(const Duration(minutes: 2)),
    );
    await sync.retry('local-1-1');
    expect(h.server.tagCreates, 1);
    expect(h.server.trailCreates, 1);
    expect(
      h.store.box<TrailEntity>().getAll().single.syncState,
      TrailSyncState.pending,
    );
  });

  test(
    'download preserves pending captures and only unsynced picks are uploaded',
    () async {
      final h = await harness();
      await upgradePhotoQueue(h.store);
      const id = 'trail0000000010';
      const pendingId = 'point0000000010';
      const completedId = 'point0000000020';
      const firstPhoto = '/api/v1/files/assets/asset0000000030/one.jpg';
      const secondPhoto = '/api/v1/files/assets/asset0000000040/two.jpg';
      const routePhoto = '/api/v1/files/assets/asset0000000050/route.jpg';
      h.server.trails[id] = {
        'id': id,
        'name': 'Downloaded capture',
        'author': _actor,
        'created': _stamp,
        'updated': _stamp,
      };
      h.server.photos('trail', id).add(routePhoto);
      h.server.originals[routePhoto] = [4, 5, 6];
      for (final entry in {
        pendingId: firstPhoto,
        completedId: secondPhoto,
      }.entries) {
        h.server.waypoints[entry.key] = {
          'id': entry.key,
          'lat': 46.0,
          'lon': 7.0,
          'author': _actor,
          'trail': id,
          'created': _stamp,
          'updated': _stamp,
        };
        h.server.photos('waypoint', entry.key).add(entry.value);
        h.server.originals[entry.value] = [1, 2, 3];
      }
      final pending = pendingPoint(
        pendingId,
        photos: [firstPhoto],
        picks: [queuePhoto('new-point.jpg')],
      );
      queuedTrail(
        h.store,
        id: id,
        photos: [routePhoto],
        points: [
          pending,
          pendingPoint(completedId, photos: [secondPhoto]),
          pendingPoint('local-2-1'),
        ],
      );
      final model = Trail.fromJson(h.server.trail(id)).copyWith(
        expand: TrailExpand(
          waypointsViaTrail: [
            Waypoint.fromJson(h.server.waypoint(pendingId)),
            Waypoint.fromJson(h.server.waypoint(completedId)),
          ],
        ),
      );
      final result = await TrailDownloadService(
        h.store,
        h.api,
        photoApi: h.api,
      ).downloadTrail(model, savedByUserId: _account);
      final downloaded = h.store.box<TrailEntity>().getAll().single;
      expect(result.photosDeferred, 1);
      expect(result.isPartial, isTrue);
      expect(downloaded.photos, [routePhoto]);
      expect(downloaded.name, 'Queued hike');
      expect(
        h.server.requests.any((request) => request.uri.path == routePhoto),
        isFalse,
      );
      expect(downloaded.waypoints, hasLength(3));
      final held = downloaded.waypoints.singleWhere(
        (point) => point.id == pendingId,
      );
      expect(held.localPhotos, [queuePhoto('new-point.jpg')]);
      expect(held.downloadedPhotos, hasLength(1));
      expect(
        File(resolvePhotoPath(directory.path, held.downloadedPhotos.single))
            .readAsBytesSync(),
        [1, 2, 3],
      );
      final completed = downloaded.waypoints.singleWhere(
        (point) => point.id == completedId,
      );
      expect(completed.localPhotos, isEmpty);
      // A persisted downloaded copy is never a permissible upload input.
      completed.localPhotos = completed.downloadedPhotos;
      h.store.box<WaypointEntity>().put(completed);
      await h.container.read(trailSyncProvider.notifier).drainIfOnline();
      expect(h.server.waypointCreates, 1);
      expect(h.server.fileUploads, 1);
      expect(h.server.uploadedFilenames, ['new-point.jpg']);
      expect(h.store.box<TrailEntity>().getAll().single.photos, [routePhoto]);
      expect(
        h.store.box<WaypointEntity>().get(held.obxId)!.downloadedPhotos,
        held.downloadedPhotos,
      );
      expect(
        h.store.box<TrailEntity>().getAll().single.syncState,
        TrailSyncState.synced,
      );
      expect(
        h.server.requests
            .where((request) => request.fileCount > 0)
            .single
            .uri
            .path,
        '/api/v1/assets',
      );
    },
  );

  test('a stamped capture keeps only working downloaded waypoint copies through retire and strict Update', () async {
    final h = await harness();
    await upgradePhotoQueue(h.store);
    const localId = 'local-1-1';
    const trailId = 'trail0000000010';
    const keptKey = 'local-2-1';
    const keptId = 'point0000000010';
    const removedKey = 'local-3-1';
    const removedId = 'point0000000020';
    const keptPhoto = '/api/v1/files/assets/asset0000000030/one.jpg';
    const removedPhoto = '/api/v1/files/assets/asset0000000040/two.jpg';
    h.server.trails[trailId] = {
      'id': trailId,
      'name': 'Stamped trail',
      'author': _actor,
      'created': _stamp,
      'updated': _stamp,
    };
    for (final entry in {keptId: keptPhoto, removedId: removedPhoto}.entries) {
      h.server.waypoints[entry.key] = {
        'id': entry.key,
        'lat': 46.0,
        'lon': 7.0,
        'author': _actor,
        'trail': trailId,
        'created': _stamp,
        'updated': _stamp,
      };
      h.server.photos('waypoint', entry.key).add(entry.value);
      h.server.originals[entry.value] = [4, 5, 6];
    }
    File pick(String key, String name) {
      final file = File(
        '${unsyncedWaypointPhotoDir(directory.path, _account, localId, key)}/$name',
      );
      file.parent.createSync(recursive: true);
      return file..writeAsBytesSync([8]);
    }

    final pending = pick(keptKey, 'pending.jpg');
    final previouslyUploaded = pick(removedKey, 'already-uploaded.jpg');
    queuedTrail(
      h.store,
      points: [
        pendingPoint(keptKey, picks: [pending.path]),
        pendingPoint(removedKey, picks: [previouslyUploaded.path]),
      ],
    );
    writeServerTrailId(h.store, localId: localId, serverId: trailId);
    writeServerWaypointId(
      h.store,
      localId: localId,
      waypointLocalKey: keptKey,
      serverWaypointId: keptId,
      serverPhotoFilenames: [keptPhoto],
    );
    writeServerWaypointId(
      h.store,
      localId: localId,
      waypointLocalKey: removedKey,
      serverWaypointId: removedId,
      serverPhotoFilenames: [removedPhoto],
      completedPhotoPaths: [previouslyUploaded.path],
    );
    final service = TrailDownloadService(h.store, h.api, photoApi: h.api);
    final result = await service.downloadTrail(
      Trail.fromJson(h.server.trail(trailId)),
      savedByUserId: _account,
    );
    expect(result.photosDeferred, 0); // Both listed waypoint photos are ready.
    expect(result.isPartial, isTrue); // The new pick is still queued.
    WaypointEntity kept() => h.store
        .box<TrailEntity>()
        .getAll()
        .single
        .waypoints
        .singleWhere((point) => point.id == keptId);
    final old = File(
      resolvePhotoPath(directory.path, kept().downloadedPhotos.single),
    );
    expect(old.readAsBytesSync(), [4, 5, 6]);
    expect(kept().localPhotos, [pending.path]);

    await h.container.read(trailSyncProvider.notifier).drainIfOnline();
    final retained = h.store.box<TrailEntity>().getAll().single;
    expect(retained.syncState, TrailSyncState.synced);
    expect(retained.savedByUserIds, [_account]);
    expect(
      Directory(unsyncedTrailPhotoDir(directory.path, _account, localId))
          .existsSync(),
      isFalse,
    );
    expect(h.server.uploadedFilenames, ['pending.jpg']);
    expect(kept().localPhotos, isEmpty);
    expect(old.readAsBytesSync(), [4, 5, 6]);

    h.server.deletedWaypoints.add(removedId);
    h.server.originals[keptPhoto] = [9];
    expect(
      (await service.refreshTrail(trailId, savedByUserId: _account)).isPartial,
      isFalse,
    );
    expect(h.store.box<WaypointEntity>().getAll().map((point) => point.id), [
      keptId,
    ]);
    expect(kept().localPhotos, isEmpty);
    expect(
      kept().downloadedPhotos.map(
        (path) =>
            File(resolvePhotoPath(directory.path, path)).readAsBytesSync(),
      ),
      [
        [9],
        [1, 2, 3],
      ],
    );
    expect(old.existsSync(), isFalse);
  });

  test('queued relative photo paths survive a mobile container relocation', () async {
    final h = await harness();
    final oldDocs = Directory('${directory.path}/Documents')..createSync();
    final picked = File(
      '${unsyncedTrailPhotoDir(oldDocs.path, _account, 'local-1-1')}/picked.jpg',
    );
    picked.parent.createSync(recursive: true);
    picked.writeAsBytesSync([1, 2, 3]);
    queuedTrail(h.store, picks: [storePhotoPath(oldDocs.path, picked.path)]);
    final relocated = Directory('${directory.path}/relocated')..createSync();
    final newDocs = oldDocs.renameSync('${relocated.path}/Documents');
    PathProviderPlatform.instance = _Documents(newDocs.path);
    configurePhotoDocumentsDirectory(newDocs.path);
    await h.container.read(trailSyncProvider.notifier).drainIfOnline();
    expect(h.server.fileUploads, 1);
    expect(h.server.trailCreates, 1);
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
  });
  test('partial queue receipts survive journal cleanup on sign out', () async {
    final h = await harness();
    final firstPath = queuePhoto('one.jpg');
    final secondPath = queuePhoto('two.jpg');
    queuedTrail(h.store, picks: [firstPath, secondPath]);
    h.server.failAfterFirstFile = true;
    final sync = h.container.read(trailSyncProvider.notifier);
    await sync.drainIfOnline();
    final remaining = h.store.box<TrailEntity>().getAll().single;
    expect(remaining.localPhotos.map(resolveStoredPhotoPath), [secondPath]);
    expect(remaining.photos, hasLength(1));
    final keys = h.server.assetRequests.single.uploadKeys;
    await h.container.read(photoMutationServiceProvider).dropScope(_actor);
    h.container.invalidate(photoMutationServiceProvider);
    h.container.read(apiProvider.notifier).renewSession();
    now = now.add(const Duration(hours: 1));
    final reopened = h.container.read(photoMutationServiceProvider);
    await reopened.drain('another-account');
    final base = h.api.options.baseUrl;
    h.api.options.baseUrl = 'https://b.example/api/v1';
    await reopened.drain(_actor);
    h.api.options.baseUrl = base;
    expect(h.server.assetRequests, hasLength(1));
    await sync.retry('local-1-1');
    expect(h.server.assetRequests.last.uploadKeys, [keys.last]);
    expect(h.server.fileUploads, 2);
    expect(h.server.trailCreates, 1);
    expect(h.server.photos('trail', h.server.trails.keys.single), hasLength(2));
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
  });

  for (final migrate in [false, true]) {
    test(
      '${migrate ? 'migrated' : 'new'} journal replays a committed upload after a lost reply and service restart',
      () async {
        final h = await harness();
        // A modern resumed row is created after the one-time queue upgrade.
        await upgradePhotoQueue(h.store);
        final saved = await h.container
            .read(trailSaveProvider.notifier)
            .createTrail(
              Trail.empty().copyWith(name: 'Resumed hike'),
              authorId: _actor,
              newPhotos: [],
            );
        final created = saved.trail;
        final pick = queuePhoto('reply-lost.jpg');
        queuedTrail(h.store, id: created.id, picks: [pick]);
        final oldService = h.container.read(photoMutationServiceProvider);
        Future<File> journalFile() async {
          final root = Directory('${directory.path}/photo-mutations');
          final files = await root
              .list(recursive: true)
              .where((file) => file is File && file.path.endsWith('.json'))
              .cast<File>()
              .toList();
          return files.single;
        }

        if (migrate) {
          await reserve(
            h,
            target: PhotoTarget.trail(created.id),
            actorId: _actor,
            newPhotos: [pick],
          );
          final file = await journalFile();
          final job = jsonDecode(await file.readAsString()) as Map;
          ((job['files'] as List).single as Map).remove('uploadKey');
          await file.writeAsString(jsonEncode(job), flush: true);
        }
        h.server.beforeAssetUpload = (request) async {
          final job =
              jsonDecode(await (await journalFile()).readAsString()) as Map;
          final entry = (job['files'] as List).single as Map;
          expect(request.uploadKeys, [entry['uploadKey']]);
          expect(entry['uploadKey'], isNot(entry['key']));
        };
        h.server.dropNextUploadReply = true;
        final sync = h.container.read(trailSyncProvider.notifier);
        await sync.drainIfOnline();
        expect(h.server.assetRequests, hasLength(1));
        final key = h.server.assetRequests.single.uploadKeys.single;
        expect(h.server.fileUploads, 1);
        final committed = h.server.photos('trail', created.id).single;
        expect(h.store.box<TrailEntity>().getAll().single.photos, isEmpty);
        expect(File(pick).existsSync(), isTrue);
        h.container.invalidate(photoMutationServiceProvider);
        expect(
          h.container.read(photoMutationServiceProvider),
          isNot(same(oldService)),
        );
        now = now.add(const Duration(hours: 1));
        await sync.retry('local-1-1');
        expect(h.server.assetRequests.map((r) => r.uploadKeys), [
          [key],
          [key],
        ]);
        expect(h.server.photos('trail', created.id), [committed]);
        expect(h.server.fileUploads, 1);
        expect(h.server.trailCreates, 1);
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
        expect(h.container.read(toastProvider), isEmpty);
        expect(h.server.assetRequests.map((r) => r.reuseExactPhoto), [
          ['true'],
          ['true'],
        ]);
      },
    );
  }

  test('cross-trail synthetic reuse replays only the second public trail after a lost reply', () async {
    final h = await harness();
    await upgradePhotoQueue(h.store);
    final save = h.container.read(trailSaveProvider.notifier);
    Future<String> publicTrail(String name) async {
      final saved = await save.createTrail(
        Trail.empty().copyWith(name: name, public: true),
        authorId: _actor,
        newPhotos: [],
      );
      expect(saved.trail.public, isTrue);
      return saved.trail.id;
    }

    final trailA = await publicTrail('Public trail A');
    final trailB = await publicTrail('Public trail B');
    final pickA = queuePhoto('trail-a.jpg');
    final pickB = queuePhoto('trail-b.jpg', localId: 'local-2-1');
    const bytes = [1, 2, 3];
    File(pickA).writeAsBytesSync(bytes);
    File(pickB).writeAsBytesSync(bytes);
    final sync = h.container.read(trailSyncProvider.notifier);
    queuedTrail(h.store, id: trailA, picks: [pickA]);
    await sync.drainIfOnline();
    final keyA = h.server.assetRequests.single.uploadKeys.single;
    final shared = h.server.photos('trail', trailA).single;
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    expect(File(pickA).existsSync(), isFalse);

    // Two independent target associations, one scripted asset. This does
    // not exercise selection, visibility rules or storage in Go.
    h.server.syntheticNextAssetByTarget['trail:$trailB'] =
        h.server._uploadReceipts[keyA]!.asset;
    queuedTrail(h.store, id: trailB, localId: 'local-2-1', picks: [pickB]);
    h.server.dropNextUploadReply = true;
    await sync.drainIfOnline();
    final keyB = h.server.assetRequests.last.uploadKeys.single;
    expect(keyB, isNot(keyA));
    final row = h.store.box<TrailEntity>().getAll().single;
    expect(row.id, trailB);
    expect(row.photos, isEmpty);
    expect(row.localPhotos.map(resolveStoredPhotoPath), [pickB]);
    final entry =
        (readJob(journalFiles().single)['files'] as List).single as Map;
    expect(entry['uploadKey'], keyB);
    final copyB = File(resolveStoredPhotoPath(entry['path'] as String));
    expect(copyB.existsSync(), isTrue);
    expect(File(pickB).existsSync(), isTrue);
    final associations = {
      'trail:$trailA': [shared],
      'trail:$trailB': [shared],
    };
    expect(h.server.targetPhotos, associations);

    h.container.invalidate(photoMutationServiceProvider);
    now = now.add(const Duration(hours: 1));
    await sync.retry('local-2-1');
    await sync.drainIfOnline();
    expect(h.server.assetRequests.map((r) => (r.method, r.target)), [
      ('PUT', trailA),
      ('PUT', trailB),
      ('PUT', trailB),
    ]);
    expect(h.server.assetRequests.map((r) => r.uploadKeys), [
      [keyA],
      [keyB],
      [keyB],
    ]);
    expect(h.server.assetRequests.map((r) => r.wireFiles.single.name), [
      'trail-a.jpg',
      'trail-b.jpg',
      'trail-b.jpg',
    ]);
    expect(h.server.assetRequests.map((r) => r.wireFiles.single.bytes), [
      bytes,
      bytes,
      bytes,
    ]);
    expect(h.server.targetPhotos, associations);
    expect(h.server.originals.keys, [shared]);
    expect(h.server.fileUploads, 1);
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    expect(journalFiles(), isEmpty);
    expect(File(pickB).existsSync(), isFalse);
    expect(copyB.existsSync(), isFalse);
    expect(
      await h.container.read(photoMutationServiceProvider).pendingCount(_actor),
      0,
    );
    expect(h.server.assetRequests.map((r) => r.reuseExactPhoto), [
      ['true'],
      ['true'],
      ['true'],
    ]);
  });

  test('cancelling after a same-target replay unlinks only the synthetic new association', () async {
    final h = await harness();
    final saved = await h.container
        .read(trailSaveProvider.notifier)
        .createTrail(
          Trail.empty().copyWith(name: 'Edited trail'),
          authorId: _actor,
          newPhotos: [first],
        );
    final target = PhotoTarget.trail(saved.trail.id);
    final trusted = saved.trail.photos.single;
    final trustedKey = h.server.assetRequests.single.uploadKeys.single;
    second.writeAsBytesSync(first.readAsBytesSync());
    final journal = h.container.read(photoMutationServiceProvider);
    h.server.dropNextUploadReply = true;
    final lost = await journal.apply(
      target: target,
      actorId: _actor,
      existingPhotos: [trusted],
      newPhotos: [second.path],
    );
    final managed = lost.pendingPaths.single;
    expect(lost.photos, [trusted]);
    expect(File(managed).existsSync(), isTrue);
    final freshKey = h.server.assetRequests.last.uploadKeys.single;
    expect(freshKey, isNot(trustedKey));
    final fresh = h.server.photos('trail', target.id).last;
    expect(photoAssetId(fresh), isNot(photoAssetId(trusted)));

    h.container.invalidate(photoMutationServiceProvider);
    now = now.add(const Duration(hours: 1));
    final reopened = h.container.read(photoMutationServiceProvider);
    final replayed = await reopened.apply(
      target: target,
      actorId: _actor,
      existingPhotos: [trusted],
    );
    expect(replayed.photos, [trusted, fresh]);
    expect(replayed.editorUploadReceipts, {managed: fresh});
    expect(replayed.pending, isFalse);
    expect(h.server.photos('trail', target.id), [trusted, fresh]);
    expect(h.server.fileUploads, 2);

    final cancelled = await reopened.apply(
      target: target,
      actorId: _actor,
      existingPhotos: replayed.photos,
      removedPendingPaths: [managed],
    );
    expect(cancelled.photos, [trusted]);
    expect(cancelled.pending, isFalse);
    final deletion = h.server.requests.singleWhere((r) => r.method == 'DELETE');
    expect(deletion.uri.path, '/api/v1/assets/${photoAssetId(fresh)}');
    expect(deletion.uri.queryParameters, target.fields);
    expect(h.server.photos('trail', target.id), [trusted]);

    await reopened.acknowledge(target, _actor);
    await reopened.drain(_actor);
    expect(journalFiles(), isEmpty);
    expect(h.server.assetRequests.map((r) => r.uploadKeys), [
      [trustedKey],
      [freshKey],
      [freshKey],
    ]);
    expect(h.server.assetRequests.map((r) => r.reuseExactPhoto), [
      ['true'],
      ['true'],
      ['true'],
    ]);
  });

  for (final partial in [false, true]) {
    test(
      'T5-DI-01: a synthetic re-pick survives a lost DELETE reply (${partial ? 'partial' : 'success'})',
      () async {
        final h = await harness();
        final save = h.container.read(trailSaveProvider.notifier);
        final kept = (await save.createTrail(
          Trail.empty().copyWith(name: 'Other public trail', public: true),
          authorId: _actor,
          newPhotos: [first],
        )).trail;
        final edited = (await save.createTrail(
          Trail.empty().copyWith(name: 'Edited public trail', public: true),
          authorId: _actor,
          newPhotos: [],
        )).trail;
        final keyA = h.server.assetRequests.single.uploadKeys.single;
        final shared = kept.photos.single;
        final target = PhotoTarget.trail(edited.id);
        final asset = h.server._uploadReceipts[keyA]!.asset;
        final targetLink = 'trail:${target.id}';
        // Both targets link X before deletion. The adapter scripts replies;
        // it does not exercise Go reuse or test actual DB link identity.
        h.server.syntheticNextAssetByTarget[targetLink] = asset;
        final journal = h.container.read(photoMutationServiceProvider);
        final initial = await journal.apply(
          target: target,
          actorId: _actor,
          newPhotos: [first.path],
        );
        expect(initial.photos, [shared]);
        final oldKey = h.server.assetRequests.last.uploadKeys.single;
        await journal.acknowledge(target, _actor);

        final deleteUri = Uri.parse(
          '${h.api.options.baseUrl}/assets/${photoAssetId(shared)}',
        ).replace(queryParameters: target.fields);
        Iterable<Uri> deletions() => h.server.requests
            .where((r) => r.method == 'DELETE')
            .map((r) => r.uri);
        h.server.dropNextDeleteReply = true;
        final lost = await journal.apply(
          target: target,
          actorId: _actor,
          existingPhotos: initial.photos,
          removedPhotos: [shared],
        );
        expect(lost.pending, isTrue);
        expect(readJob(journalFiles().single)['removed'], [shared]);
        expect(deletions(), [deleteUri]);
        expect(h.server.photos('trail', edited.id), isEmpty);
        expect(h.server.photos('trail', kept.id), [shared]);

        second.writeAsBytesSync(first.readAsBytesSync());
        final tail = File('${directory.path}/tail.jpg')..writeAsBytesSync([9]);
        h.server.syntheticNextAssetByTarget[targetLink] = asset;
        h.server.failAfterFirstFile = partial;
        h.container.invalidate(photoMutationServiceProvider);
        now = now.add(const Duration(hours: 1));
        final reopened = h.container.read(photoMutationServiceProvider);
        final restored = await reopened.apply(
          target: target,
          actorId: _actor,
          newPhotos: [second.path, if (partial) tail.path],
        );
        final repick = h.server.assetRequests.last;
        expect(repick.target, edited.id);
        expect(repick.uploadKeys.first, isNot(anyOf(keyA, oldKey)));
        expect(repick.wireFiles.first.bytes, first.readAsBytesSync());
        expect(repick.reuseExactPhoto, ['true']);
        expect(deletions(), [
          deleteUri,
        ], reason: 'Do not retry the stale DELETE');
        expect(restored.photos, [shared]);
        expect(restored.pending, partial);
        expect(restored.pendingPaths, hasLength(partial ? 1 : 0));
        expect(readJob(journalFiles().single)['removed'], isEmpty);
        expect(h.server.photos('trail', edited.id), [shared]);
        expect(h.server.photos('trail', kept.id), [shared]);

        final deletedAgain = await reopened.apply(
          target: target,
          actorId: _actor,
          existingPhotos: restored.photos,
          removedPhotos: [shared],
        );
        expect(deletions(), [deleteUri, deleteUri]);
        expect(deletedAgain.pending, isFalse);
        expect(deletedAgain.photos, isNot(contains(shared)));
        if (partial) {
          expect(deletedAgain.photos, hasLength(1));
          expect(h.server.assetRequests.last.uploadKeys, [
            repick.uploadKeys.last,
          ]);
        } else {
          expect(deletedAgain.photos, isEmpty);
        }
        expect(h.server.photos('trail', edited.id), deletedAgain.photos);
        expect(h.server.photos('trail', kept.id), [shared]);
        await reopened.acknowledge(target, _actor);
        expect(journalFiles(), isEmpty);
      },
    );
  }

  for (final lostReply in [true, false]) {
    test(
      'F-01: re-pick after a legacy filename DELETE (${lostReply ? 'reply lost' : 'settled'})',
      () async {
        final h = await harness();
        final save = h.container.read(trailSaveProvider.notifier);
        final kept = (await save.createTrail(
          Trail.empty().copyWith(name: 'Kept public trail', public: true),
          authorId: _actor,
          newPhotos: [first],
        )).trail;
        final edited = (await save.createTrail(
          Trail.empty().copyWith(name: 'Edited public trail', public: true),
          authorId: _actor,
          newPhotos: [],
        )).trail;
        final assetKey = h.server.assetRequests.single.uploadKeys.single;
        final shared = kept.photos.single;
        final legacy = Uri.parse(shared).pathSegments.last;
        final target = PhotoTarget.trail(edited.id);
        final association = 'trail:${target.id}';
        final asset = h.server._uploadReceipts[assetKey]!.asset;
        h.server.syntheticNextAssetByTarget[association] = asset;
        final journal = h.container.read(photoMutationServiceProvider);
        final attached = await journal.apply(
          target: target,
          actorId: _actor,
          newPhotos: [first.path],
        );
        expect(attached.photos, [shared]);
        final oldKey = h.server.assetRequests.last.uploadKeys.single;
        await journal.acknowledge(target, _actor);

        Iterable<Uri> deletions() => h.server.requests
            .where((r) => r.method == 'DELETE')
            .map((r) => r.uri);
        final deleteUri = Uri.parse(
          '${h.api.options.baseUrl}/assets/${photoAssetId(shared)}',
        ).replace(queryParameters: target.fields);
        h.server.dropNextDeleteReply = lostReply;
        final deletion = await journal.apply(
          target: target,
          actorId: _actor,
          existingPhotos: [legacy],
          removedPhotos: [legacy],
        );
        expect(deletion.pending, lostReply);
        final job = readJob(journalFiles().single);
        expect(job['removed'], lostReply ? [legacy] : isEmpty);
        if (!lostReply) expect(job['deleted'], [legacy, shared]);
        expect(deletions(), [deleteUri]);
        expect(h.server.photos('trail', edited.id), isEmpty);
        expect(h.server.photos('trail', kept.id), [shared]);

        second.writeAsBytesSync(first.readAsBytesSync());
        h.server.syntheticNextAssetByTarget[association] = asset;
        final queued = await journal.apply(
          target: target,
          actorId: _actor,
          newPhotos: [second.path],
          retryImmediately: false,
          existingPhotosAreAuthoritative: false,
        );
        String? queuedKey;
        if (lostReply) {
          expect(queued.pendingPaths, hasLength(1));
          expect(h.server.assetRequests, hasLength(2));
          final waiting = readJob(journalFiles().single)['files'] as List;
          queuedKey = (waiting.single as Map)['uploadKey'] as String;
          h.container.invalidate(photoMutationServiceProvider);
          now = now.add(const Duration(hours: 1));
        }
        final reopened = h.container.read(photoMutationServiceProvider);
        final restored = lostReply
            ? await reopened.apply(target: target, actorId: _actor)
            : queued;

        expect(deletions(), [
          deleteUri,
        ], reason: 'No stale DELETE of the re-pick');
        expect(restored.pending, isFalse);
        final fresh = restored.photos.single;
        expect(h.server.photos('trail', edited.id), [fresh]);
        expect(fresh, lostReply ? isNot(shared) : shared);
        final managed = restored.editorUploadReceipts.keys.single;
        expect(restored.editorUploadReceipts[managed], fresh);
        expect(h.server.assetRequests, hasLength(3));
        final repick = h.server.assetRequests.last;
        expect(repick.target, edited.id);
        expect(repick.wireFiles.single.bytes, first.readAsBytesSync());
        expect(repick.uploadKeys.single, isNot(anyOf(assetKey, oldKey)));
        if (lostReply) expect(repick.uploadKeys, [queuedKey]);
        expect(repick.reuseExactPhoto, lostReply ? isEmpty : ['true']);

        final cancelled = await reopened.apply(
          target: target,
          actorId: _actor,
          existingPhotos: restored.photos,
          removedPendingPaths: [managed],
        );
        expect(cancelled.photos, isEmpty);
        expect(cancelled.pending, isFalse);
        expect(deletions(), [
          deleteUri,
          Uri.parse('${h.api.options.baseUrl}/assets/${photoAssetId(fresh)}')
              .replace(queryParameters: target.fields),
        ]);
        expect(h.server.photos('trail', edited.id), isEmpty);
        expect(h.server.photos('trail', kept.id), [shared]);
        await reopened.acknowledge(target, _actor);
        expect(journalFiles(), isEmpty);
      },
    );
  }

  test(
    'a removed upload key rejects only its file after a partial replay',
    () async {
      final h = await harness();
      queuedTrail(
        h.store,
        picks: [
          queuePhoto('one.jpg'),
          queuePhoto('two.jpg'),
          queuePhoto('three.jpg'),
        ],
      );
      h.server.dropNextUploadReply = true;
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      final keys = h.server.assetRequests.single.uploadKeys;
      final id = h.server.trails.keys.single;
      final attached = List<String>.of(h.server.photos('trail', id));
      expect(attached, hasLength(3));
      await AssetPhotoClient(h.api).remove(attached[1], PhotoTarget.trail(id));
      now = now.add(const Duration(hours: 1));
      await sync.retry('local-1-1');
      expect(h.server.assetRequests.map((r) => r.uploadKeys), [
        keys,
        keys,
        [keys.last],
      ]);
      expect(h.server.photos('trail', id), [attached.first, attached.last]);
      expect(h.server.fileUploads, 3);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(
        h.container.read(toastProvider).single.text,
        "Trail saved, but 1 photo couldn't be saved.",
      );
    },
  );

  test(
    'an older asset server can ignore keys for distinct equal-byte picks',
    () async {
      final h = await harness();
      h.server.recognizeUploadKeys = false;
      queuedTrail(
        h.store,
        picks: [queuePhoto('one.jpg'), queuePhoto('two.jpg')],
      );
      await h.container.read(trailSyncProvider.notifier).drainIfOnline();
      final keys = h.server.assetRequests.single.uploadKeys;
      expect(keys.toSet(), hasLength(2));
      expect(h.server.fileUploads, 2);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  for (final assets in [true, false]) {
    test(
      'proxy text 404 retains ${assets ? 'stamped' : 'unstamped'} queued photos until recovery',
      () async {
        final h = await harness();
        final picks = [
          queuePhoto('proxy-one.jpg'),
          queuePhoto('proxy-two.jpg'),
        ];
        queuedTrail(h.store, picks: picks);
        final sync = h.container.read(trailSyncProvider.notifier);
        if (assets) {
          h.server.uploadStatus = 503;
          await sync.drainIfOnline();
          h.server.uploadStatus = null;
        }
        h.server.proxyMissing = true;
        now = now.add(const Duration(hours: 1));
        await sync.retry('local-1-1');
        final retained = h.store.box<TrailEntity>().getAll().single;
        expect(retained.localPhotos.map(resolveStoredPhotoPath), picks);
        expect(picks.every((path) => File(path).existsSync()), isTrue);
        expect(h.server.fileUploads, 0);
        h.server.proxyMissing = false;
        now = now.add(const Duration(hours: 1));
        await sync.retry('local-1-1');
        expect(h.server.fileUploads, 2);
        expect(h.server.trailCreates, 1);
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      },
    );
  }

  test(
    'a proxy batch limit splits queued requests without rejecting good photos',
    () async {
      final h = await harness();
      queuedTrail(
        h.store,
        picks: [for (var i = 0; i < 5; i++) queuePhoto('batch-$i.jpg')],
      );
      h.server.maxFilesPerRequest = 2;
      await h.container.read(trailSyncProvider.notifier).drainIfOnline();
      final keys = h.server.assetRequests.first.uploadKeys;
      expect(h.server.assetRequests.map((r) => r.uploadKeys), [
        keys,
        keys.take(3).toList(),
        keys.take(2).toList(),
        keys.skip(2).take(2).toList(),
        keys.skip(4).toList(),
      ]);
      expect(h.server.fileUploads, 5);
      expect(
        h.server.photos('trail', h.server.trails.keys.single),
        hasLength(5),
      );
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(h.container.read(toastProvider), isEmpty);
    },
  );

  test(
    'a transient empty-data 400 keeps every queued photo for the next pass',
    () async {
      final h = await harness();
      final picks = [
        queuePhoto('transient-one.jpg'),
        queuePhoto('transient-two.jpg'),
      ];
      queuedTrail(h.store, picks: picks);
      h.server.emptyUploadErrors = 10;
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      expect(
        h.store.box<TrailEntity>().getAll().single.localPhotos.map(
          resolveStoredPhotoPath,
        ),
        picks,
      );
      expect(h.server.fileUploads, 0);
      expect(h.container.read(toastProvider), isEmpty);
      final keys = h.server.assetRequests.first.uploadKeys;
      expect(h.server.assetRequests.last.uploadKeys, [keys.first]);
      h.server.emptyUploadErrors = 0;
      now = now.add(const Duration(hours: 1));
      await sync.retry('local-1-1');
      expect(h.server.assetRequests.last.uploadKeys, keys);
      expect(h.server.fileUploads, 2);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  test(
    'an Asset validation failure rejects only its invalid queued file',
    () async {
      final h = await harness();
      await upgradePhotoQueue(h.store);
      const id = 'trail0000000010';
      h.server.trails[id] = {
        'id': id,
        'name': 'Older server',
        'author': _actor,
        'created': _stamp,
        'updated': _stamp,
      };
      final oversized = File(queuePhoto('too-large.jpg'))
          .openSync(mode: FileMode.write);
      oversized.truncateSync(21 * 1024 * 1024);
      oversized.closeSync();
      queuedTrail(
        h.store,
        id: id,
        picks: [
          queuePhoto('good-first.jpg'),
          queuePhoto('too-large.jpg'),
          queuePhoto('good-last.jpg'),
        ],
      );
      h.server.invalidAssetName = 'too-large.jpg';
      await h.container.read(trailSyncProvider.notifier).drainIfOnline();
      expect(h.server.fileUploads, 2);
      expect(h.server.photos('trail', id), hasLength(2));
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(h.container.read(toastProvider).single.text, contains('1 photo'));
      expect(
        h.container.read(toastProvider).single.text,
        isNot(contains('50 MiB')),
      );
    },
  );

  test('an editor rename keeps queued trail and waypoint upload receipts until the next drain', () async {
    final h = await harness();
    await seedResumedCapture(h);
    h.server.uploadStatus = 503;
    final sync = h.container.read(trailSyncProvider.notifier);
    await sync.drainIfOnline();
    h.server.uploadStatus = null;
    now = now.add(const Duration(hours: 1));
    final before = h.store.box<TrailEntity>().getAll().single.toModel();
    final edited = before.copyWith(
      name: 'Renamed',
      expand: before.expand!.copyWith(
        waypointsViaTrail: [
          before.expand!.waypointsViaTrail!.single.copyWith(
            name: 'Renamed point',
          ),
        ],
      ),
    );
    await h.container
        .read(trailSaveProvider.notifier)
        .updateTrail(
          before,
          edited,
          authorId: _actor,
          newPhotos: const [],
          removedPhotoFilenames: const [],
        );
    expect(h.server.fileUploads, 2);
    expect(h.store.box<TrailEntity>().getAll().single.localPhotos, isNotEmpty);
    await sync.retry('local-1-1');
    expect(h.server.fileUploads, 2);
    expect(h.server.photos('trail', 'trail0000000010'), hasLength(1));
    expect(h.server.photos('waypoint', 'point0000000010'), hasLength(1));
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
  });

  for (final removalDue in [false, true]) {
    test(
      'a waypoint removal keeps its capture pending ${removalDue ? 'when due' : 'during backoff'} and completes after recovery',
      () async {
        late ({
          ProviderContainer container,
          Dio api,
          _PhotoServer server,
          Store store,
        })
        h;
        h = await harness(
          hasQueuedTarget: (target, actor, base) => hasQueuedPhotoTarget(
            h.store,
            accountId: _account,
            kind: target.kind,
            targetId: target.id,
          ),
          cancellationHook: (target, actor, base, paths) =>
              removeQueuedPhotoSources(
                h.store,
                accountId: _account,
                kind: target.kind,
                targetId: target.id,
                paths: paths,
              ),
        );
        await seedResumedCapture(h);
        h.server.uploadStatus = 503;
        final sync = h.container.read(trailSyncProvider.notifier);
        await sync.drainIfOnline();
        h.server.uploadStatus = null;
        now = now.add(const Duration(hours: 1));
        final before = h.store.box<TrailEntity>().getAll().single.toModel();
        final uploaded =
            (await h.container
                    .read(trailSaveProvider.notifier)
                    .updateTrail(
                      before,
                      before.copyWith(
                        name: 'Renamed',
                        expand: before.expand!.copyWith(
                          waypointsViaTrail: [
                            before.expand!.waypointsViaTrail!.single.copyWith(
                              name: 'Renamed point',
                            ),
                          ],
                        ),
                      ),
                      authorId: _actor,
                      newPhotos: const [],
                      removedPhotoFilenames: const [],
                    ))
                .trail;
        expect(h.server.fileUploads, 2);
        final point = uploaded.expand!.waypointsViaTrail!.single;
        final sources = h.store
            .box<TrailEntity>()
            .getAll()
            .single
            .waypoints
            .single
            .localPhotos;
        h.server.deleteStatus = 503;
        await h.container
            .read(waypointSaveProvider.notifier)
            .updateWaypoint(
              point,
              point.copyWith(
                photos: const [],
                localPhotos: const [],
                removedPendingPhotos: sources,
              ),
              authorId: _actor,
            );
        final journal = h.container.read(photoMutationServiceProvider);
        expect(await journal.pendingCount(_actor), 1);
        expect(
          h.store
              .box<TrailEntity>()
              .getAll()
              .single
              .waypoints
              .single
              .localPhotos,
          isEmpty,
        );
        if (removalDue) now = now.add(const Duration(hours: 1));
        await sync.retry('local-1-1');
        expect(h.store.box<TrailEntity>().getAll(), hasLength(1));
        final deletes = h.server.requests
            .where(
              (request) =>
                  request.method == 'DELETE' &&
                  request.uri.path.contains('/assets/'),
            )
            .length;
        expect(deletes, removalDue ? 2 : 1);
        await journal.drain(_actor);
        expect(
          h.server.requests.where(
            (request) =>
                request.method == 'DELETE' &&
                request.uri.path.contains('/assets/'),
          ),
          hasLength(deletes),
        );
        h.server.deleteStatus = null;
        now = now.add(const Duration(hours: 6));
        await sync.retry('local-1-1');
        expect(h.server.photos('waypoint', point.id), isEmpty);
        expect(
          h.server.requests.where(
            (request) =>
                request.method == 'DELETE' &&
                request.uri.path.contains('/assets/'),
          ),
          hasLength(deletes + 1),
        );
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
        expect(await journal.pendingCount(_actor), 0);
        expect(
          await journal.hasJob(PhotoTarget.waypoint(point.id), _actor),
          isFalse,
        );
      },
    );
  }

  test(
    'a queue-owned removal without a capture resumes in the standalone drain',
    () async {
      late ({
        ProviderContainer container,
        Dio api,
        _PhotoServer server,
        Store store,
      })
      h;
      h = await harness(
        hasQueuedTarget: (target, actor, base) => hasQueuedPhotoTarget(
          h.store,
          accountId: _account,
          kind: target.kind,
          targetId: target.id,
        ),
        cancellationHook: (target, actor, base, paths) =>
            removeQueuedPhotoSources(
              h.store,
              accountId: _account,
              kind: target.kind,
              targetId: target.id,
              paths: paths,
            ),
      );
      await seedResumedCapture(h);
      final point = h.store.box<TrailEntity>().getAll().single.waypoints.single;
      final source = point.localPhotos.single;
      final journal = h.container.read(photoMutationServiceProvider);
      final uploaded = await journal.apply(
        target: PhotoTarget.waypoint(point.id),
        actorId: _actor,
        newPhotos: [source],
      );
      expect(uploaded.pending, isFalse);
      h.server.deleteStatus = 503;
      final removed = await journal.apply(
        target: PhotoTarget.waypoint(point.id),
        actorId: _actor,
        removedPendingPaths: [source],
        existingPhotos: uploaded.photos,
      );
      expect(removed.pending, isTrue);
      deleteLocalTrailRow(h.store, 'local-1-1', accountId: _account);
      h.server.deleteStatus = null;
      now = now.add(const Duration(hours: 1));
      await journal.drain(_actor);
      expect(h.server.photos('waypoint', point.id), isEmpty);
      expect(await journal.pendingCount(_actor), 0);
      expect(
        await journal.hasJob(PhotoTarget.waypoint(point.id), _actor),
        isFalse,
      );
      expect(
        h.server.requests.where(
          (request) =>
              request.method == 'DELETE' &&
              request.uri.path.contains('/assets/'),
        ),
        hasLength(2),
      );
    },
  );

  for (final scenario in [
    (receipt: false, guestStatus: 401, logout: false),
    (receipt: false, guestStatus: 401, logout: true),
    (receipt: true, guestStatus: 401, logout: false),
    (receipt: false, guestStatus: 404, logout: false),
  ]) {
    test(
      'a guest capture keeps its waypoint and copies (${scenario.receipt ? 'removal receipt' : scenario.guestStatus}${scenario.logout ? ', account invalidation' : ''}) and finishes after the account returns',
      () async {
        var signOuts = 0;
        late ({
          ProviderContainer container,
          Dio api,
          _PhotoServer server,
          Store store,
        })
        h;
        h = await harness(
          onSessionInvalid: (_) async {
            signOuts++;
            if (scenario.logout) {
              h.container.read(apiProvider.notifier).renewSession();
              h.container.invalidate(waypointSaveProvider);
              h.store.box<UserEntity>().removeAll();
            }
          },
        );
        await seedResumedCapture(h);
        final row = h.store.box<TrailEntity>().getAll().single;
        row.localPhotos = [];
        h.store.box<TrailEntity>().put(row);
        final point = row.waypoints.single;
        final source = resolveStoredPhotoPath(point.localPhotos.single);
        final journal = h.container.read(photoMutationServiceProvider);
        if (scenario.receipt) {
          await journal.apply(
            target: PhotoTarget.waypoint(point.id),
            actorId: _actor,
            newPhotos: [source],
          );
        } else {
          await reserve(
            h,
            target: PhotoTarget.waypoint(point.id),
            actorId: _actor,
            newPhotos: [source],
          );
        }
        if (scenario.receipt) {
          await reserve(
            h,
            target: PhotoTarget.waypoint(point.id),
            actorId: _actor,
            removedPhotos: ['legacy-old.jpg'],
          );
        }
        h.server.guest = true;
        h.server.guestAssetStatus = scenario.guestStatus;
        final sync = h.container.read(trailSyncProvider.notifier);
        await sync.drainIfOnline();
        final retained = h.store.box<TrailEntity>().getAll().single;
        expect(retained.waypoints.map((point) => point.id), [point.id]);
        if (!scenario.receipt) {
          expect(retained.waypoints.single.localPhotos, isNotEmpty);
          expect(File(source).existsSync(), isTrue);
        } else {
          expect(retained.waypoints.single.photos, hasLength(1));
        }
        expect(
          await journal.hasJob(PhotoTarget.waypoint(point.id), _actor),
          isTrue,
        );
        expect(await journal.pendingCount(_actor), 1);
        expect(h.container.read(toastProvider), isEmpty);
        expect(signOuts, greaterThan(0));
        h.server.guest = false;
        if (scenario.logout) {
          expect(h.store.box<UserEntity>().getAll(), isEmpty);
          _seedAccount(h.store, 'https://a.example');
        }
        now = now.add(const Duration(hours: 1));
        await sync.retry('local-1-1');
        await sync.drainIfOnline();
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
        expect(h.server.fileUploads, 1);
        expect(h.server.photos('waypoint', point.id), hasLength(1));
        expect(
          await journal.hasJob(PhotoTarget.waypoint(point.id), _actor),
          isFalse,
        );
        expect(File(source).existsSync(), isFalse);
        expect(h.container.read(toastProvider), isEmpty);
      },
    );
  }

  test(
    'a confirmed deleted waypoint does not block the next queued waypoint',
    () async {
      final h = await harness();
      await seedResumedCapture(h);
      final row = h.store.box<TrailEntity>().getAll().single;
      final removedSource = resolveStoredPhotoPath(
        row.waypoints.single.localPhotos.single,
      );
      row.waypoints.add(
        pendingPoint('local-2-1', picks: [queuePhoto('next-point.jpg')]),
      );
      h.store.box<TrailEntity>().put(row);
      await h.api.delete('/waypoint/point0000000010');
      await h.container.read(trailSyncProvider.notifier).drainIfOnline();
      expect(h.server.waypointCreates, 1);
      expect(h.server.photos('waypoint', 'point0000000001'), hasLength(1));
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(File(removedSource).existsSync(), isFalse);
      expect(h.container.read(toastProvider), isEmpty);
      expect(h.server.waypointDeletes, 1);
      expect(
        h.server.requests.where(
          (request) =>
              request.method == 'GET' &&
              request.uri.path.endsWith('/waypoint/point0000000010'),
        ),
        hasLength(1),
      );
    },
  );

  test(
    'an editor waypoint deletion reconciles the capture before its next drain',
    () async {
      final h = await harness(stubAuth: true);
      await seedResumedCapture(h);
      final row = h.store.box<TrailEntity>().getAll().single;
      final removedSource = resolveStoredPhotoPath(
        row.waypoints.single.localPhotos.single,
      );
      row.waypoints.add(
        pendingPoint('local-2-1', picks: [queuePhoto('next-point.jpg')]),
      );
      h.store.box<TrailEntity>().put(row);
      h.server.uploadStatus = 503;
      h.server.failedWaypointWrites = 1;
      final sync = h.container.read(trailSyncProvider.notifier);
      await sync.drainIfOnline();
      h.server.uploadStatus = null;
      now = now.add(const Duration(hours: 1));
      final before = h.store.box<TrailEntity>().getAll().single.toModel();
      final edited = before.copyWith(
        expand: before.expand!.copyWith(
          waypointsViaTrail: before.expand!.waypointsViaTrail!
              .where((point) => point.id != 'point0000000010')
              .toList(),
        ),
      );
      final saved = await h.container
          .read(trailSaveProvider.notifier)
          .updateTrail(
            before,
            edited,
            authorId: _actor,
            newPhotos: const [],
            removedPhotoFilenames: const [],
          );
      expect(saved.hadWaypointFailures, isFalse);
      expect(
        h.store.box<TrailEntity>().getAll().single.waypoints.map(
          (point) => point.id,
        ),
        ['local-2-1'],
      );
      expect(File(removedSource).existsSync(), isFalse);
      await sync.retry('local-1-1');
      expect(h.server.waypointCreates, 1);
      expect(h.server.photos('waypoint', 'point0000000001'), hasLength(1));
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      expect(h.container.read(toastProvider), isEmpty);
      expect(h.server.waypointDeletes, 1);
      expect(
        await h.container
            .read(photoMutationServiceProvider)
            .pendingCount(_actor),
        0,
      );
    },
  );

  test('a backed-off queued job stays with its row through journal drain and confirmed sign-out', () async {
    final h = await harness();
    await seedResumedCapture(h);
    h.server.uploadStatus = 503;
    final sync = h.container.read(trailSyncProvider.notifier);
    await sync.drainIfOnline();
    h.server.uploadStatus = null;
    now = now.add(const Duration(hours: 1));
    final journal = h.container.read(photoMutationServiceProvider);
    await journal.drain(_actor);
    expect(
      h.server.fileUploads,
      0,
      reason: 'The queue must persist its own receipts.',
    );
    await journal.dropScope(_actor);
    h.container.invalidate(photoMutationServiceProvider);
    _seedAccount(h.store, 'https://a.example');
    h.container.read(apiProvider.notifier).renewSession();
    await sync.retry('local-1-1');
    expect(h.server.fileUploads, 2);
    expect(h.store.box<TrailEntity>().getAll(), isEmpty);
  });

  for (final seedJournal in [true, false]) {
    test(
      seedJournal
          ? 'removing queued trail and waypoint photos cancels their sources before the next drain'
          : 'removing queued photos before their first journal job prevents a later upload',
      () async {
        final h = await harness(useProductionJournal: true);
        await seedResumedCapture(h);
        final row = h.store.box<TrailEntity>().getAll().single;
        final point = row.waypoints.single;
        if (seedJournal) {
          await reserve(
            h,
            target: PhotoTarget.trail(row.id),
            actorId: _actor,
            newPhotos: row.localPhotos,
          );
          await reserve(
            h,
            target: PhotoTarget.waypoint(point.id),
            actorId: _actor,
            newPhotos: point.localPhotos,
          );
        }
        final before = row.toModel();
        final edited = before.copyWith(
          localPhotos: const [],
          expand: before.expand!.copyWith(
            waypointsViaTrail: [
              before.expand!.waypointsViaTrail!.single.copyWith(
                localPhotos: const [],
                removedPendingPhotos: point.localPhotos,
              ),
            ],
          ),
        );
        await h.container
            .read(trailSaveProvider.notifier)
            .updateTrail(
              before,
              edited,
              authorId: _actor,
              newPhotos: const [],
              removedPhotoFilenames: const [],
              removedPendingPaths: row.localPhotos,
            );
        final updated = h.store.box<TrailEntity>().getAll().single;
        expect(updated.localPhotos, isEmpty);
        expect(updated.waypoints.single.localPhotos, isEmpty);
        await h.container.read(trailSyncProvider.notifier).retry('local-1-1');
        expect(h.server.fileUploads, 0);
        expect(
          h.server.requests.where(
            (request) => request.uri.path.endsWith('/assets'),
          ),
          isEmpty,
        );
        final journalRoot = Directory('${directory.path}/photo-mutations');
        final remainingJobs = await journalRoot.exists()
            ? await journalRoot
                  .list(recursive: true)
                  .where((file) => file is File && file.path.endsWith('.json'))
                  .toList()
            : const <FileSystemEntity>[];
        expect(remainingJobs, isEmpty);
      },
    );
  }

  test('a failed waypoint edit keeps its queued source until cancellation can be saved', () async {
    final h = await harness(useProductionJournal: true);
    await seedResumedCapture(h);
    final row = h.store.box<TrailEntity>().getAll().single;
    final point = row.waypoints.single;
    final journal = h.container.read(photoMutationServiceProvider);
    await reserve(
      h,
      target: PhotoTarget.waypoint(point.id),
      actorId: _actor,
      newPhotos: point.localPhotos,
    );
    h.api.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'POST' &&
              options.uri.path.endsWith('/waypoint/${point.id}')) {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(requestOptions: options, statusCode: 503),
              ),
            );
          } else {
            handler.next(options);
          }
        },
      ),
    );
    final before = row.toModel();
    final edited = before.copyWith(
      expand: before.expand!.copyWith(
        waypointsViaTrail: [
          before.expand!.waypointsViaTrail!.single.copyWith(
            localPhotos: const [],
            removedPendingPhotos: point.localPhotos,
          ),
        ],
      ),
    );
    final result = await h.container
        .read(trailSaveProvider.notifier)
        .updateTrail(
          before,
          edited,
          authorId: _actor,
          newPhotos: const [],
          removedPhotoFilenames: const [],
        );
    expect(result.hadWaypointFailures, isTrue);
    expect(
      h.store.box<TrailEntity>().getAll().single.waypoints.single.localPhotos,
      point.localPhotos,
    );
    expect(
      await journal.pendingPaths(PhotoTarget.waypoint(point.id), _actor),
      hasLength(1),
    );
  });

  test(
    'a cancelled queued source stays cancelled when its database write fails',
    () async {
      final h = await harness(
        cancellationHook: (target, actor, base, paths) {
          throw StateError('Database is temporarily unavailable');
        },
      );
      await seedResumedCapture(h);
      final row = h.store.box<TrailEntity>().getAll().single;
      await reserve(
        h,
        target: PhotoTarget.trail(row.id),
        actorId: _actor,
        newPhotos: row.localPhotos,
      );
      await expectLater(
        reserve(
          h,
          target: PhotoTarget.trail(row.id),
          actorId: _actor,
          removedPendingPaths: row.localPhotos,
        ),
        throwsStateError,
      );
      expect(
        h.store.box<TrailEntity>().getAll().single.localPhotos,
        isNotEmpty,
      );
      final waypointId = row.waypoints.single.id;
      await h.container.read(trailSyncProvider.notifier).retry('local-1-1');
      expect(h.server.photos('trail', row.id), isEmpty);
      expect(h.server.photos('waypoint', waypointId), hasLength(1));
      expect(h.server.fileUploads, 1);
      expect(h.store.box<TrailEntity>().getAll(), isEmpty);
    },
  );

  for (final waypointTarget in [false, true]) {
    test(
      '${waypointTarget ? 'waypoint' : 'trail'} replacement photo remains queued after its old source is cancelled',
      () async {
        late Store callbackStore;
        final h = await harness(
          cancellationHook: (target, actor, base, paths) {
            removeQueuedPhotoSources(
              callbackStore,
              accountId: _account,
              kind: target.kind,
              targetId: target.id,
              paths: paths,
            );
          },
        );
        callbackStore = h.store;
        await seedResumedCapture(h);
        final row = h.store.box<TrailEntity>().getAll().single;
        final point = row.waypoints.single;
        if (waypointTarget) {
          row.localPhotos = [];
          h.store.box<TrailEntity>().put(row);
        } else {
          point.localPhotos = [];
          h.store.box<WaypointEntity>().put(point);
        }
        final target = waypointTarget
            ? PhotoTarget.waypoint(point.id)
            : PhotoTarget.trail(row.id);
        final oldPaths = List<String>.of(
          waypointTarget ? point.localPhotos : row.localPhotos,
        );
        await reserve(h, target: target, actorId: _actor, newPhotos: oldPaths);
        final replacement = File('${directory.path}/replacement.jpg')
          ..writeAsBytesSync([7, 8, 9]);
        h.server.uploadStatus = 503;
        if (waypointTarget) {
          final before = point.toModel();
          await h.container
              .read(waypointSaveProvider.notifier)
              .updateWaypoint(
                before,
                before.copyWith(
                  localPhotos: [replacement.path],
                  removedPendingPhotos: oldPaths,
                ),
                authorId: _actor,
              );
        } else {
          final before = row.toModel();
          await h.container
              .read(trailSaveProvider.notifier)
              .updateTrail(
                before,
                before.copyWith(localPhotos: [replacement.path]),
                authorId: _actor,
                newPhotos: [replacement],
                removedPhotoFilenames: const [],
                removedPendingPaths: oldPaths,
              );
        }
        final persisted = h.store.box<TrailEntity>().getAll().single;
        expect(
          waypointTarget
              ? persisted.waypoints.single.localPhotos
              : persisted.localPhotos,
          isEmpty,
        );
        final sync = h.container.read(trailSyncProvider.notifier);
        now = now.add(const Duration(hours: 1));
        await sync.retry('local-1-1');
        expect(
          h.store.box<TrailEntity>().getAll(),
          hasLength(1),
          reason: 'A pending journal replacement keeps its capture queued even without row source paths.',
        );
        expect(h.server.fileUploads, 0);
        h.server.uploadStatus = null;
        now = now.add(const Duration(hours: 1));
        await sync.retry('local-1-1');
        expect(h.server.fileUploads, 1);
        expect(h.server.uploadedFilenames, ['replacement.jpg']);
        expect(h.server.photos(target.kind, target.id), hasLength(1));
        expect(h.store.box<TrailEntity>().getAll(), isEmpty);
      },
    );
  }
}
