import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/downloaded_tile_package_entity.dart';
import 'package:wanderer/entities/region_entity.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/device_network_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/world_map_download_provider.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/services/tile_proxy_server.dart';
import 'package:wanderer/services/world_archive_download.dart';
import 'package:wanderer/store/account_data_purge.dart';
import 'package:wanderer/util/region/file_path.dart';
import 'package:wanderer/util/region/map_cache_path.dart';

import '../services/archive_test_server.dart';
import '../services/glyph_test_server.dart';
import 'world_map_test_support.dart';

const _wifi = {'network': 'en0', 'unmeteredWifi': true};
const _metered = {'network': 'cell0', 'unmeteredWifi': false};

const _fixtures = 'test/fixtures/pmtiles';

/// 4 font stacks of 256 ranges and 2 themes of 4 sprite files.
const _fontAndIconFiles = 4 * 256 + 2 * 4;

/// The `/map/style-sources` request of the real provider, without the store
/// that keeps a copy of the answer.
class _InstanceSources extends MapStyleSourcesNotifier {
  @override
  Future<MapStyleSources> build() async {
    final response = await ref.watch(apiProvider).get('/map/style-sources');
    return MapStyleSources.fromJson(response.data);
  }
}

/// The real coordinator with no wait before an attempt and a clock the test
/// moves; it only records what its steps returned.
class _Download extends WorldMapDownload {
  _Download(this.clock);

  final DateTime Function() clock;
  final fonts = <bool>[];
  final archive = <WorldArchiveResult>[];

  @override
  Duration get startDelay => Duration.zero;

  @override
  DateTime now() => clock();

  @override
  Future<bool> warmFonts(CancelToken token) async {
    final complete = await super.warmFonts(token);
    fonts.add(complete);
    return complete;
  }

  @override
  Future<WorldArchiveResult> attempt(CancelToken token) async {
    final result = await super.attempt(token);
    archive.add(result);
    return result;
  }
}

/// Every file below [root] with a digest of its content, except `avatars`.
Map<String, int> _snapshot(Directory root) {
  final files = <String, int>{};
  for (final entity in root.listSync(recursive: true)) {
    if (entity is! File) continue;
    final path = p.relative(entity.path, from: root.path);
    if (p.split(path).first == 'avatars') continue;
    files[path] = Object.hashAll(entity.readAsBytesSync());
  }
  return files;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final world = File('$_fixtures/world.pmtiles').readAsBytesSync();

  late Directory documents;
  late ArchiveTestServer instance;
  late GlyphTestServer fontHost;
  late String unreachable;
  late TileProxyServer proxy;
  MockStreamHandlerEventSink? platform;
  final containers = <ProviderContainer>[];
  var clock = DateTime.utc(2026, 12, 11, 12);

  void stopApp() {
    for (final container in containers) {
      container.dispose();
    }
    containers.clear();
  }

  setUp(() async {
    HttpOverrides.global = null;
    documents = Directory.systemTemp.createTempSync('world_map_lifecycle_');
    PathProviderPlatform.instance = FakePathProvider(documents.path);
    messenger.setMockMethodCallHandler(
      const MethodChannel('disk_space_2'),
      (call) async => 10000.0,
    );
    messenger.setMockStreamHandler(
      networkStateChannel,
      MockStreamHandler.inline(onListen: (_, sink) => platform = sink),
    );

    fontHost = await GlyphTestServer.start();
    instance = await ArchiveTestServer.start(Uint8List.fromList(world));
    final addresses = fontHost.addresses();
    instance.jsonRoutes['/api/v1/map/style-sources'] = jsonEncode({
      'tileUrl': 'https://tiles.example.test/{z}/{x}/{y}.pbf',
      'glyphUrl': addresses.glyphUrl,
      'spriteUrl': addresses.spriteUrl,
    });

    final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    unreachable = 'http://127.0.0.1:${closed.port}';
    await closed.close();

    final regions = [
      _region(documents.path, 'small', minLon: 0, maxLon: 5.625),
      _region(
        documents.path,
        'large',
        minLon: -10,
        maxLon: 20,
        minLat: 30,
        maxLat: 50,
      ),
    ];
    proxy = await TileProxyServer.startWith(
      secret: 'secret',
      cacheRoot: p.join(documents.path, 'map_cache'),
      worldArchivePath: worldArchivePath(documents.path),
      regions: () => regions,
      styleSources: () => null,
      demTemplate: () => null,
    );
  });

  tearDown(() async {
    stopApp();
    messenger.setMockStreamHandler(networkStateChannel, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('disk_space_2'),
      null,
    );
    await proxy.stop();
    await instance.close();
    await fontHost.close();
    documents.deleteSync(recursive: true);
  });

  _Download startApp(String userId) {
    final download = _Download(() => clock);
    final container = ProviderContainer(
      overrides: [
        cookieJarProvider.overrideWithValue(
          PersistCookieJar(storage: MemoryCookieStorage()),
        ),
        authProvider.overrideWith(() => TestAuth(testUser(userId))),
        mapStyleSourcesProvider.overrideWith(() => _InstanceSources()),
        worldMapDownloadProvider.overrideWith(() => download),
      ],
    );
    containers.add(container);
    platform = null;
    container.read(apiProvider.notifier).updateBaseUrl(instance.serverUrl);
    container.read(worldMapDownloadProvider.notifier);
    return download;
  }

  void pointAt(String serverUrl) =>
      containers.last.read(apiProvider.notifier).updateBaseUrl(serverUrl);

  Future<void> emit(Map<String, Object> state) async {
    await until(() => platform != null, 'the network stream to be listened to');
    platform!.success(state);
    final container = containers.last;
    await until(
      () => container.read(deviceNetworkProvider)?.network == state['network'],
      'the network event',
    );
  }

  /// A few turns of the real event loop, enough for a timer of zero length and
  /// the request it starts to have shown up.
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

  Future<(int, List<int>)> get(String path) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('${proxy.baseUrl}/$path'));
      final response = await request.close();
      final body = await response.fold<List<int>>(
        [],
        (all, chunk) => all..addAll(chunk),
      );
      return (response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }

  Future<(int, String)> getTile(String path) async {
    final (status, body) = await get('vector/$path.pbf');
    return (status, latin1.decode(body));
  }

  File archiveFile() => File(worldArchivePath(documents.path));
  File partFile() => File('${archiveFile().path}.part');
  File resumeFile() => File('${archiveFile().path}.part.json');
  String cacheRoot() => p.join(documents.path, 'map_cache');
  File marker() => File(p.join(cacheRoot(), 'glyphs', '.complete'));
  int archiveRequests() =>
      instance.requests.where((r) => r.path == ArchiveTestServer.route).length;

  void expectFontsAndIconsOnDisk() {
    var present = 0;
    for (final stack in allowedFontstacks) {
      for (var i = 0; i < 256; i++) {
        final file = File(
          glyphCacheFilePath(cacheRoot(), stack, '${i * 256}-${i * 256 + 255}'),
        );
        expect(file.existsSync(), GlyphTestServer.hasRange(i), reason: '$i');
        if (file.existsSync()) present++;
      }
    }
    expect(present, greaterThan(0));
    for (final theme in ['light', 'dark']) {
      for (final suffix in ['.json', '.png', '@2x.json', '@2x.png']) {
        final file = File(spriteCacheFilePath(cacheRoot(), '$theme$suffix'));
        expect(file.existsSync(), isTrue, reason: '$theme$suffix');
      }
    }
    expect(marker().existsSync(), isTrue);
  }

  test(
    'one archive and one font set from the first start to a second account',
    () async {
      // 1. The first start of the app: nothing on disk, the server is down.
      var download = startApp('user1');
      pointAt(unreachable);
      expect(
        (await getTile('6/32/23')).$2,
        contains('small'),
        reason: 'regions work without the world archive',
      );
      expect((await getTile('6/34/23')).$1, HttpStatus.serviceUnavailable);

      await emit(_wifi);
      await until(() => download.archive.isNotEmpty, 'the first attempt');
      expect(download.fonts, [false]);
      expect(download.archive, [WorldArchiveResult.notNow]);
      expect(archiveFile().existsSync(), isFalse);
      expect(partFile().existsSync(), isFalse);
      expect(marker().existsSync(), isFalse);
      expect(instance.requests, isEmpty);
      expect(fontHost.requests, isEmpty);
      expect((await getTile('6/34/23')).$1, HttpStatus.serviceUnavailable);

      // 2. The server is back but has no archive yet. The fonts and icons are
      // fetched all the same.
      instance.fixedStatus = HttpStatus.notFound;
      pointAt(instance.serverUrl);
      clock = clock.add(const Duration(minutes: 16));
      download.resume();
      await until(
        () => download.archive.length == 2,
        'the second attempt',
        timeout: const Duration(minutes: 3),
      );
      expect(download.fonts, [false, true]);
      expect(download.archive.last, WorldArchiveResult.notNow);
      expect(archiveRequests(), 1);
      expect(fontHost.requests, hasLength(_fontAndIconFiles));
      expectFontsAndIconsOnDisk();
      expect(archiveFile().existsSync(), isFalse);
      expect(partFile().existsSync(), isFalse);

      // On a metered network nothing is asked, however late it is.
      await emit(_metered);
      clock = clock.add(const Duration(hours: 2));
      download.resume();
      await settle();
      final instanceRequests = instance.requests.length;
      expect(archiveRequests(), 1);
      expect(fontHost.requests, hasLength(_fontAndIconFiles));
      expect(download.archive, hasLength(2));

      // 3. The archive exists. Wi-Fi is back, and the connection drops in
      // the middle of the file.
      instance
        ..fixedStatus = null
        ..dropAfter = 100;
      await emit(_wifi);
      await until(() => download.archive.length == 3, 'the dropped attempt');
      expect(download.archive.last, WorldArchiveResult.progressed);
      expect(archiveRequests(), 2);
      expect(partFile().lengthSync(), 100);
      expect(resumeFile().existsSync(), isTrue);
      expect(archiveFile().existsSync(), isFalse);
      expect(instance.requests.length, greaterThan(instanceRequests));
      expect(fontHost.requests, hasLength(_fontAndIconFiles));

      // 4. The app is started again. The server's file has been replaced in
      // the meantime, so the partial file cannot be continued.
      stopApp();
      final replaced = Uint8List.fromList([...world, ...List.filled(64, 7)]);
      instance
        ..content = replaced
        ..etag = '"v2"'
        ..dropAfter = null;
      download = startApp('user1');
      await emit(_wifi);
      await until(() => archiveFile().existsSync(), 'the finished archive');
      await until(() => download.archive.isNotEmpty, 'the attempt to end');
      expect(download.fonts, [true]);
      expect(download.archive, [WorldArchiveResult.ready]);
      expect(archiveFile().readAsBytesSync(), replaced);
      expect(partFile().existsSync(), isFalse);
      expect(resumeFile().existsSync(), isFalse);
      expect(archiveRequests(), 3);
      expect(instance.requests.last.header('range'), 'bytes=100-');
      expect(instance.requests.last.header('if-range'), '"v1"');
      expect(fontHost.requests, hasLength(_fontAndIconFiles));

      // 5. The proxy, which was never restarted, serves from every archive in
      // order: the smallest region, a larger one, the world archive.
      expect((await getTile('6/32/23')).$2, contains('small'));
      expect((await getTile('6/33/23')).$2, contains('large'));
      final (worldStatus, worldBody) = await getTile('6/34/23');
      expect(worldStatus, HttpStatus.ok);
      expect(worldBody, contains('world'));
      expect((await getTile('7/69/46')).$1, HttpStatus.serviceUnavailable);

      // The font host is gone. A font and an icon come from the device.
      fontHost.dropConnections = true;
      final stack = allowedFontstacks.first;
      final (fontStatus, font) = await get(
        'glyphs/${Uri.encodeComponent(stack)}/0-255.pbf',
      );
      expect(fontStatus, HttpStatus.ok);
      expect(
        font,
        File(glyphCacheFilePath(cacheRoot(), stack, '0-255')).readAsBytesSync(),
      );
      final (iconStatus, _) = await get('sprite/dark@2x.png');
      expect(iconStatus, HttpStatus.ok);
      expect(fontHost.requests, hasLength(_fontAndIconFiles));
      fontHost.dropConnections = false;

      // 6. Sign out, clear what belongs to the account, sign in as somebody
      // else, and start the app twice more.
      final avatars = File(p.join(documents.path, 'avatars', 'a.png'))
        ..createSync(recursive: true);
      final before = _snapshot(documents);
      expect(
        before.keys,
        contains(p.join('regions', 'small', 'vector.pmtiles')),
      );
      expect(before.keys, contains(p.join('world', 'world.pmtiles')));

      final auth = containers.last.read(authProvider.notifier) as TestAuth;
      await auth.logout();
      await purgeAccountScopedDirectories(documents.path);
      expect(avatars.existsSync(), isFalse);
      auth.signIn(testUser('user2'));
      await settle();
      expect(archiveRequests(), 3);
      expect(fontHost.requests, hasLength(_fontAndIconFiles));
      expect(_snapshot(documents), before);

      for (var start = 0; start < 2; start++) {
        stopApp();
        final later = startApp('user2');
        await emit(_wifi);
        await until(() => later.archive.isNotEmpty, 'the attempt to end');
        expect(later.fonts, [true]);
        expect(later.archive, [WorldArchiveResult.ready]);
        await settle();
        expect(archiveRequests(), 3);
        expect(fontHost.requests, hasLength(_fontAndIconFiles));
        expect(_snapshot(documents), before);
      }
      expect(instance.requests.map((r) => r.path).toSet(), {
        ArchiveTestServer.route,
        '/api/v1/map/style-sources',
      });
      expect((await getTile('6/34/23')).$2, contains('world'));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

/// A region whose archive is a copy of the fixture of the same name, stored
/// where the app stores region archives.
RegionEntity _region(
  String documents,
  String path, {
  required double minLon,
  required double maxLon,
  double minLat = 40,
  double maxLat = 46,
}) {
  return RegionEntity(
      path: path,
      id: 'rec-$path',
      name: path,
      minLon: minLon,
      minLat: minLat,
      maxLon: maxLon,
      maxLat: maxLat,
    )
    ..vectorPackage.target = DownloadedTilePackageEntity(
      localFilePath: _copyRegionFile(documents, path),
      downloadedAtUtc: null,
    );
}

String _copyRegionFile(String documents, String path) {
  final target = regionVectorPath(documents, path);
  Directory(p.dirname(target)).createSync(recursive: true);
  File('$_fixtures/$path.pmtiles').copySync(target);
  return target;
}
