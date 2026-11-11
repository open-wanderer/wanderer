import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/entities/waypoint_entity.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/objectbox.g.dart';
import 'package:wanderer/services/trail_download_service.dart';
import 'package:wanderer/util/gpx/conversion.dart';

const account = 'account00000001';
const otherAccount = 'account00000002';
const trailId = 'trail0000000001';
const waypointId = 'waypoint0000001';
const server = 'https://fixture.example';
const first = '/api/v1/assets/asset0000000001/file';
const second = '/api/v1/assets/asset0000000002/file';
const third = '/api/v1/assets/asset0000000003/file';
const trailPath = '/api/v1/trail/$trailId';
const navPath = '/api/v1/valhalla/navigate';
const gpxPath = '/api/v1/files/trails/$trailId/track.gpx';
const originalGpx =
    '<gpx><trk><trkseg><trkpt lat="47" lon="8"/>'
    '<trkpt lat="47.1" lon="8.1"/></trkseg></trk></gpx>';
const changedGpx =
    '<gpx><trk><trkseg><trkpt lat="47" lon="8"/>'
    '<trkpt lat="48" lon="9"/></trkseg></trk></gpx>';

Map<String, dynamic> waypointRow({
  String id = waypointId,
  String parent = trailId,
  String name = 'Water',
  List<String> photos = const [],
}) => {
  'id': id,
  'trail': parent,
  'name': name,
  'lat': 47.1,
  'lon': 8.1,
  'created': '2026-01-01T00:00:00Z',
  'updated': '2026-01-01T00:00:00Z',
  'collectionId': 'waypoints',
  'collectionName': 'waypoints',
  'photos': photos,
};

Map<String, dynamic> trailRow({
  String id = trailId,
  String name = 'First snapshot',
  List<String> photos = const [],
  int thumbnail = 0,
  List<Map<String, dynamic>> waypoints = const [],
  bool gpx = false,
}) => {
  'id': id,
  'name': name,
  'created': '2026-01-01T00:00:00Z',
  'updated': '2026-01-01T00:00:00Z',
  'collectionId': 'trails',
  'collectionName': 'trails',
  'photos': photos,
  'thumbnail': thumbnail,
  if (gpx) 'gpx': 'track.gpx',
  'expand': {'waypoints_via_trail': waypoints},
};

Map<String, Object> navigation(String instruction, {bool changed = false}) => {
  'shape': [
    [47, 8],
    if (changed) [48, 9] else [47.1, 8.1],
  ],
  'maneuvers': [
    {'instruction': instruction, 'length': 1, 'begin_shape_index': 0},
  ],
};

Trail trailModel(Map<String, dynamic> row, {String? gpx}) {
  final trail = Trail.fromJson(row);
  return gpx == null
      ? trail
      : trail.copyWith(
          expand: trail.expand!.copyWith(
            gpxData: gpx,
            gpx: parseGpxSafely(gpx),
          ),
        );
}

class _Documents extends PathProviderPlatform {
  _Documents(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

/// Runs the real Flutter/Dio file and ObjectBox transaction code; only the
/// network adapter and platform documents directory are supplied by the test.
class OfflineTrailFixture {
  OfflineTrailFixture() {
    root = Directory.systemTemp.createTempSync('offline-trail-');
    documents = Directory(p.join(root.path, 'documents'))..createSync();
    store = Store(getObjectBoxModel(), directory: p.join(root.path, 'db'));
    final originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Documents(documents.path);
    api = Dio(BaseOptions(baseUrl: '$server/api/v1'))
      ..httpClientAdapter = adapter;
    selectAccount(account);
    addTearDown(() {
      api.close(force: true);
      store.close();
      PathProviderPlatform.instance = originalPaths;
      root.deleteSync(recursive: true);
    });
  }

  late final Directory root;
  late final Directory documents;
  late Store store;
  late final Dio api;
  final adapter = OfflineTrailServer();

  TrailDownloadService get service =>
      TrailDownloadService(store, api, photoApi: api);
  TrailEntity get stored => store.box<TrailEntity>().getAll().single;
  List<String> waypointCopies(WaypointEntity waypoint) =>
      waypoint.downloadedPhotos;

  void selectAccount(String id) {
    store.box<UserEntity>()
      ..removeAll()
      ..put(
        UserEntity(
          id: id,
          collectionId: 'users',
          collectionName: 'users',
          actorId: 'actor-$id',
          username: id,
          preferredUsername: id,
          email: '$id@example.com',
          iri: '$server/u/$id',
          serverUrl: server,
          created: DateTime.utc(2026),
          updated: DateTime.utc(2026),
        ),
      );
  }

  File file(String path) =>
      File(p.isAbsolute(path) ? path : p.join(documents.path, path));
  List<int> bytes(String path) => file(path).readAsBytesSync();

  Set<String> get files => documents
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .map((file) => file.path)
      .toSet();

  Future<void> seed(Map<String, dynamic> row, {String? gpx}) async {
    if (gpx != null) adapter.json(navPath, navigation('Previous directions'));
    await service.downloadTrail(
      trailModel(row, gpx: gpx),
      savedByUserId: account,
    );
    adapter.requests.clear();
  }

  void reopen() {
    store.close();
    store = Store(getObjectBoxModel(), directory: p.join(root.path, 'db'));
  }
}

class OfflineTrailServer implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  final handlers = <String, FutureOr<ResponseBody> Function(RequestOptions)>{};
  bool offline = false;

  void photo(String path, List<int> bytes, {int status = 200}) {
    handlers[path] = (_) => ResponseBody.fromBytes(
      bytes,
      status,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
        Headers.contentTypeHeader: ['image/jpeg'],
      },
    );
  }

  void json(
    String path,
    Object body, {
    int status = 200,
    Map<String, List<String>> headers = const {},
  }) {
    handlers[path] = (_) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
        ...headers,
      },
    );
  }

  void inventory(Map<String, dynamic> row, {bool marked = true}) => json(
    trailPath,
    row,
    headers: {
      if (marked) 'X-Wanderer-Photo-Inventory': ['complete'],
    },
  );

  void gpx(String body, {int status = 200}) {
    handlers[gpxPath] = (_) => ResponseBody.fromString(body, status);
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (offline) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'Offline fixture',
      );
    }
    final handler = handlers[options.uri.path];
    if (handler == null)
      throw StateError('Unexpected ${options.method} ${options.uri}');
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Future<Object?> errorFrom(Future<dynamic> work) async {
  try {
    await work;
    return null;
  } catch (error) {
    return error;
  }
}
