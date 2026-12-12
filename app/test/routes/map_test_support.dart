import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';

const clusterPath = '/api/v1/search/trails/cluster';
const trailPath = '/api/v1/search/trails';
const healthPath = '/api/v1/health';

/// The server behind a map screen: answers every endpoint it touches and keeps
/// a log of the requests.
class MapBackend implements HttpClientAdapter {
  final requests = <String>[];

  /// When set, the answer to the trail list search waits for it.
  Completer<void>? holdTrailSearch;

  /// When set, the answer to the cluster search waits for it.
  Completer<void>? holdClusterSearch;

  /// When set, the answer to the filter bounds request waits for it.
  Completer<void>? holdFilter;

  /// The status of the health answer; 503 keeps an offline app offline when
  /// the map stops moving and the server is looked for.
  int healthStatus = 200;

  /// The trail hits the trail list search answers with; see [trailHit].
  List<Map<String, dynamic>> trailHits = [];

  /// The features the cluster search answers with; see [clusterPoint].
  List<Map<String, dynamic>> clusterFeatures = [];

  int count(String path) => requests.where((p) => p == path).length;

  int get searches => count(clusterPath) + count(trailPath);

  ResponseBody _json(Object body) => ResponseBody.fromString(
    jsonEncode(body),
    200,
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
    final path = options.uri.path;
    requests.add(path);
    if (path.endsWith('/trail/filter')) {
      await holdFilter?.future;
      return _json({
        'min_distance': 0.0,
        'max_distance': 42000.0,
        'min_elevation_gain': 0.0,
        'max_elevation_gain': 3000.0,
        'min_elevation_loss': 0.0,
        'max_elevation_loss': 2500.0,
        'min_duration': 0.0,
        'max_duration': 86400.0,
      });
    }
    if (path == clusterPath) {
      await holdClusterSearch?.future;
      return _json({'type': 'FeatureCollection', 'features': clusterFeatures});
    }
    if (path == trailPath) {
      await holdTrailSearch?.future;
      return _json({'hits': trailHits});
    }
    if (path == healthPath) {
      return ResponseBody.fromString(
        '{}',
        healthStatus,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    return _json({});
  }

  @override
  void close({bool force = false}) {}
}

/// A trail as the server's trail search returns it.
Map<String, dynamic> trailHit(
  String id, {
  String? name,
  double lat = 47.0,
  double lon = 11.0,
}) => {
  'id': id,
  'author': 'actor_1',
  'author_name': 'tester',
  'author_avatar': '',
  'name': name ?? 'Server $id',
  'description': '',
  'location': '',
  'distance': 1000.0,
  'elevation_gain': 100.0,
  'elevation_loss': 100.0,
  'duration': 3600.0,
  'difficulty': 0,
  'completed': false,
  'date': 0,
  'created': 0,
  'public': true,
  'thumbnail': '',
  'like_count': 0,
  'gpx': '',
  '_geo': {'lat': lat, 'lng': lon},
};

/// A single trail as the server's cluster search returns it.
Map<String, dynamic> clusterPoint(
  String id, {
  double lat = 47.0,
  double lon = 11.0,
}) => {
  'type': 'Feature',
  'geometry': {
    'type': 'Point',
    'coordinates': [lon, lat],
  },
  'properties': {'id': id, 'point_count': 1},
};

class MapStubApi extends Api {
  MapStubApi(this.backend);

  final MapBackend backend;

  @override
  Dio build() {
    final dio = Dio(BaseOptions(baseUrl: 'https://server.example/api/v1'));
    dio.httpClientAdapter = backend;
    return dio;
  }
}

class MapStubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

class MapStubSignedInAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user-test-id',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor-id',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.com/u/tester',
    serverUrl: 'https://example.com',
    created: DateTime(2024),
    updated: DateTime(2024),
    avatar: null,
  );
}

class _LibraryData {
  _LibraryData(this.trails);

  List<Trail> trails;
  int builds = 0;
  MapStubLibrary? live;
}

/// The library of the signed-in account, without a store behind it.
class MapStubLibrary extends TrailLibraryNotifier {
  MapStubLibrary(List<Trail> trails) : _data = _LibraryData(trails);

  MapStubLibrary._(this._data);

  final _LibraryData _data;

  /// A new notifier on the same trails, for `overrideWith`. The provider is
  /// released while nothing watches the library and built again later, and a
  /// notifier instance cannot be built twice.
  MapStubLibrary create() => MapStubLibrary._(_data);

  /// How often the library was built, by any notifier on these trails.
  int get builds => _data.builds;

  @override
  List<Trail> build() {
    _data.builds++;
    _data.live = this;
    ref.onDispose(() {
      if (_data.live == this) _data.live = null;
    });
    return _data.trails;
  }

  void replace(List<Trail> trails) {
    _data.trails = trails;
    _data.live?.state = trails;
  }
}

/// The link-slash icon the sheet shows beside its count while offline.
final offlineSheetIcon = find.byWidgetPredicate(
  (widget) =>
      widget is FaIcon && widget.icon == FontAwesomeIcons.linkSlash.data,
);

/// A trail as the library holds it: read from the device and synced.
Trail libraryTrail(
  String id, {
  double? lat,
  double? lon,
  String? name,
  DateTime? created,
}) => Trail(
  id: id,
  name: name ?? 'Trail $id',
  lat: lat,
  lon: lon,
  created: created ?? DateTime(2024),
  updated: created ?? DateTime(2024),
  isLocal: true,
  syncState: TrailSyncState.synced,
);

class MapNoCategories extends CategoryNotifier {
  @override
  Future<List<Category>> build() async => const [];
}

class MapStubSources extends MapStyleSourcesNotifier {
  @override
  Future<MapStyleSources> build() async => const MapStyleSources(
    tileUrl: 'https://tiles.example/{z}/{x}/{y}.pbf',
    glyphUrl: 'https://tiles.example/{fontstack}/{range}.pbf',
    spriteUrl: 'https://tiles.example/sprites',
  );
}

final testMapStyle = jsonEncode({
  'version': 8,
  'sources': {
    'protomaps': {
      'type': 'vector',
      'tiles': ['http://127.0.0.1:1/vector/{z}/{x}/{y}.pbf'],
    },
  },
  'layers': <Object>[],
});
