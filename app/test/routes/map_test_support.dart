import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';

const clusterPath = '/api/v1/search/trails/cluster';
const trailPath = '/api/v1/search/trails';
const healthPath = '/api/v1/health';

/// The server behind a map screen: answers every endpoint it touches and keeps
/// a log of the requests.
class MapBackend implements HttpClientAdapter {
  final requests = <String>[];

  /// When set, the answer to the trail list search waits for it.
  Completer<void>? holdTrailSearch;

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
      return _json({'type': 'FeatureCollection', 'features': <Object>[]});
    }
    if (path == trailPath) {
      await holdTrailSearch?.future;
      return _json({'hits': <Object>[]});
    }
    return _json({});
  }

  @override
  void close({bool force = false}) {}
}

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
