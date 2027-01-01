import 'dart:async';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/downloaded_tile_package_entity.dart';
import 'package:wanderer/entities/region_entity.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/glyph_sprite_cache_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/region/region_provider.dart';
import 'package:wanderer/provider/region/tile_repository_provider.dart';
import 'package:wanderer/services/tile_repository_manager.dart';
import 'package:wanderer/util/region/map_cache_path.dart';

// A region's archives hold no fonts and icons, and without them MapLibre draws
// no base map offline. So a region on the device has to fill the font cache.

class _Regions extends RegionListNotifier {
  _Regions(this.regions);
  final List<RegionEntity> regions;

  @override
  List<RegionEntity> build() => regions;
}

class _Online extends OnlineStatus {
  _Online(this.online);
  final bool online;

  @override
  bool build() => online;

  @override
  Future<bool> refresh() async => online;
}

class _Sources extends MapStyleSourcesNotifier {
  _Sources(this.load);
  final Future<MapStyleSources> Function() load;

  @override
  Future<MapStyleSources> build() => load();
}

class _Manager implements TileRepositoryManager {
  final downloads = <String>[];

  @override
  Future<void> startVectorDownload(
    String regionPath, {
    void Function(int received, int total)? onProgress,
  }) async => downloads.add('vector');

  @override
  Future<void> startDemDownload(
    String regionPath, {
    void Function(int received, int total)? onProgress,
  }) async => downloads.add('dem');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Serves every font and icon, except for URLs that [fails] picks.
class _AssetServer implements HttpClientAdapter {
  final requests = <Uri>[];
  final receiveTimeouts = <Duration?>{};
  bool Function(Uri uri) fails = (_) => false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri);
    receiveTimeouts.add(options.receiveTimeout);
    if (fails(options.uri)) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    return ResponseBody.fromString('asset', 200);
  }

  @override
  void close({bool force = false}) {}
}

const _sources = MapStyleSources(
  tileUrl: 'https://tiles.example/{z}/{x}/{y}.mvt',
  glyphUrl: 'https://assets.example/fonts/{fontstack}/{range}.pbf',
  spriteUrl: 'https://assets.example/sprites',
);

RegionEntity _region({bool vector = false, bool dem = false}) {
  final region = RegionEntity(
    id: 'r',
    name: 'Region',
    path: 'region',
    minLon: 0,
    minLat: 0,
    maxLon: 1,
    maxLat: 1,
  );
  if (vector) {
    region.vectorPackage.target = DownloadedTilePackageEntity(
      localFilePath: '/region/vector.pmtiles',
    );
  }
  if (dem) {
    region.demPackage.target = DownloadedTilePackageEntity(
      localFilePath: '/region/dem.pmtiles',
    );
  }
  return region;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory docs;
  late _AssetServer server;
  late _Manager manager;

  setUp(() {
    docs = Directory.systemTemp.createTempSync('region_map_assets');
    server = _AssetServer();
    manager = _Manager();
    messenger.setMockMethodCallHandler(pathProvider, (_) async => docs.path);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(pathProvider, null);
    docs.deleteSync(recursive: true);
  });

  ProviderContainer container({
    List<RegionEntity> regions = const [],
    bool online = true,
    Future<MapStyleSources> Function()? sources,
  }) {
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        cookieJarProvider.overrideWithValue(
          PersistCookieJar(storage: FileStorage('${docs.path}/cookies')),
        ),
        regionListNotifierProvider.overrideWith(() => _Regions(regions)),
        onlineStatusProvider.overrideWith(() => _Online(online)),
        mapStyleSourcesProvider.overrideWith(
          () => _Sources(sources ?? () async => _sources),
        ),
        tileRepositoryManagerProvider.overrideWithValue(manager),
      ],
    );
    addTearDown(container.dispose);
    container.read(apiProvider).httpClientAdapter = server;
    return container;
  }

  String root() => '${docs.path}/map_cache';

  void expectAllAssets() {
    for (final font in allowedFontstacks) {
      for (final range in ['0-255', '65280-65535']) {
        expect(
          File(glyphCacheFilePath(root(), font, range)).existsSync(),
          isTrue,
          reason: '$font $range',
        );
      }
    }
    for (final name in allowedSpriteFileNames) {
      expect(File(spriteCacheFilePath(root(), name)).existsSync(), isTrue);
    }
    expect(
      Directory(root())
          .listSync(recursive: true)
          .where((file) => file.path.contains('.warm')),
      isEmpty,
    );
  }

  for (final dem in [false, true]) {
    test('downloading the ${dem ? 'elevation' : 'vector'} data of a region '
        'caches the fonts and icons', () async {
      final c = container();
      final status = c.read(tileRepositoryStatusProvider.notifier);

      await (dem
          ? status.downloadDem('region', showNotification: false)
          : status.downloadVector('region', showNotification: false));
      expect(c.exists(glyphSpriteCacheProvider), isTrue);
      await c.read(glyphSpriteCacheProvider.future);

      expect(manager.downloads, [dem ? 'dem' : 'vector']);
      expectAllAssets();
    });
  }

  test('a region downloads although the fonts cannot be loaded', () async {
    final c = container(sources: () async => throw StateError('no sources'));

    await c
        .read(tileRepositoryStatusProvider.notifier)
        .downloadVector('region', showNotification: false);
    await pumpEventQueue();

    expect(manager.downloads, ['vector']);
    expect(c.read(glyphSpriteCacheProvider).hasError, isTrue);
  });

  test('a region does not wait for the fonts', () async {
    final c = container(sources: () => Completer<MapStyleSources>().future);

    await c
        .read(tileRepositoryStatusProvider.notifier)
        .downloadVector('region', showNotification: false)
        .timeout(const Duration(seconds: 5));

    expect(manager.downloads, ['vector']);
  });

  group('warmMapAssetsForDownloadedRegions', () {
    Future<void> warm(ProviderContainer c) => c
        .read(tileRepositoryStatusProvider.notifier)
        .warmMapAssetsForDownloadedRegions();

    test('caches them for a region that is already on the device', () async {
      await warm(container(regions: [_region(), _region(vector: true)]));
      expectAllAssets();
    });

    test('counts a region that has only elevation data', () async {
      await warm(container(regions: [_region(dem: true)]));
      expectAllAssets();
    });

    test('loads nothing without a downloaded region', () async {
      await warm(container(regions: [_region()]));
      expect(server.requests, isEmpty);
    });

    test('loads nothing offline', () async {
      await warm(container(regions: [_region(vector: true)], online: false));
      expect(server.requests, isEmpty);
    });

    test('loads only what is missing after a dropped connection', () async {
      final c = container(regions: [_region(vector: true)]);
      server.fails = (uri) => uri.path.endsWith('/0-255.pbf');
      await warm(c);
      expect(
        File(glyphCacheFilePath(root(), 'Noto Sans Regular', '0-255'))
            .existsSync(),
        isFalse,
      );

      server.fails = (_) => false;
      server.requests.clear();
      await warm(c);

      expect(server.requests, hasLength(allowedFontstacks.length));
      expectAllAssets();

      server.requests.clear();
      await warm(c);
      expect(server.requests, isEmpty);
    });

    test('recovers when the style sources failed before', () async {
      var reachable = false;
      final c = container(
        regions: [_region(vector: true)],
        sources: () async =>
            reachable ? _sources : throw StateError('no sources'),
      );
      await warm(c);
      expect(server.requests, isEmpty);

      reachable = true;
      await warm(c);
      expectAllAssets();
    });

    test('gives up on a connection that went silent', () async {
      await warm(container(regions: [_region(vector: true)]));
      expect(server.receiveTimeouts, {const Duration(seconds: 30)});
    });

    test('loads the icons and basic letters first', () async {
      await warm(container(regions: [_region(vector: true)]));

      // Eight are loaded at once, so neighbours may swap places.
      final first = server.requests.take(12 + 8).map((uri) => uri.path);
      expect(first.where((path) => path.startsWith('/sprites')), hasLength(8));
      expect(first.where((path) => path.endsWith('/0-255.pbf')), hasLength(4));
    });
  });
}
