import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/device_network_provider.dart';
import 'package:wanderer/provider/world_map_download_provider.dart';
import 'package:wanderer/services/tile_proxy_server.dart';
import 'package:wanderer/services/world_archive_download.dart';
import 'package:wanderer/util/region/file_path.dart';

import '../services/archive_test_server.dart';

class _MemoryCookieStorage implements Storage {
  final Map<String, String> _values = {};

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) async {}

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);

  @override
  Future<void> deleteAll(List<String> keys) async => _values.clear();
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.documents);

  final String documents;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents;
}

class _SignedInAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user1',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor1',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.test',
    iri: 'https://example.test/users/tester',
    serverUrl: 'https://example.test',
    created: DateTime.utc(2026),
    updated: DateTime.utc(2026),
  );
}

class _ImmediateDownload extends WorldMapDownload {
  int attempts = 0;
  final results = <WorldArchiveResult>[];

  @override
  Duration get startDelay => Duration.zero;

  @override
  Future<WorldArchiveResult> attempt(CancelToken token) async {
    attempts++;
    final result = await super.attempt(token);
    results.add(result);
    return result;
  }
}

const _metered = {'network': 'cell0', 'unmeteredWifi': false};
const _wifi = {'network': 'en0', 'unmeteredWifi': true};

Future<void> _until(bool Function() done, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Two turns of the event loop: enough for a zero-delay timer scheduled by an
/// event that has already been delivered to have fired.
Future<void> _settle() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final world = File('test/fixtures/pmtiles/world.pmtiles').readAsBytesSync();

  late Directory documents;
  late ArchiveTestServer server;
  late TileProxyServer proxy;
  late MockStreamHandlerEventSink? platform;
  final containers = <ProviderContainer>[];

  setUp(() async {
    HttpOverrides.global = null;
    documents = Directory.systemTemp.createTempSync('world_download_e2e_');
    PathProviderPlatform.instance = _FakePathProvider(documents.path);
    messenger.setMockMethodCallHandler(
      const MethodChannel('disk_space_2'),
      (call) async => 10000.0,
    );
    platform = null;
    messenger.setMockStreamHandler(
      networkStateChannel,
      MockStreamHandler.inline(onListen: (_, sink) => platform = sink),
    );
    server = await ArchiveTestServer.start(Uint8List.fromList(world));
    proxy = await TileProxyServer.startWith(
      secret: 'secret',
      cacheRoot: p.join(documents.path, 'map_cache'),
      worldArchivePath: worldArchivePath(documents.path),
      regions: () => [],
      styleSources: () => null,
      demTemplate: () => null,
    );
  });

  tearDown(() async {
    for (final container in containers) {
      container.dispose();
    }
    containers.clear();
    messenger.setMockStreamHandler(networkStateChannel, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel('disk_space_2'),
      null,
    );
    await proxy.stop();
    await server.close();
    documents.deleteSync(recursive: true);
  });

  _ImmediateDownload start() {
    final download = _ImmediateDownload();
    final container = ProviderContainer(
      overrides: [
        cookieJarProvider.overrideWithValue(
          PersistCookieJar(storage: _MemoryCookieStorage()),
        ),
        authProvider.overrideWith(_SignedInAuth.new),
        worldMapDownloadProvider.overrideWith(() => download),
      ],
    );
    containers.add(container);
    platform = null;
    container.read(apiProvider.notifier).updateBaseUrl(server.serverUrl);
    container.read(worldMapDownloadProvider.notifier);
    return download;
  }

  Future<(int, String)> getTile(String path) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse('${proxy.baseUrl}/$path'));
      final response = await request.close();
      final body = await response.fold<List<int>>(
        [],
        (all, chunk) => all..addAll(chunk),
      );
      return (response.statusCode, latin1.decode(body));
    } finally {
      client.close(force: true);
    }
  }

  Future<void> emit(Map<String, Object> state) async {
    await _until(
      () => platform != null,
      'the network stream to be listened to',
    );
    platform!.success(state);
    final container = containers.last;
    await _until(
      () => container.read(deviceNetworkProvider)?.network == state['network'],
      'the network event',
    );
  }

  final archiveFile = () => File(worldArchivePath(documents.path));

  test('an unmetered network event leads to a served world tile', () async {
    final download = start();

    expect(
      (await getTile('vector/6/34/23.pbf')).$1,
      HttpStatus.serviceUnavailable,
    );

    await emit(_metered);
    await _settle();
    expect(download.attempts, 0);
    expect(server.requests, isEmpty);

    await emit(_wifi);
    await _until(() => archiveFile().existsSync(), 'the world archive');
    await _until(() => download.results.isNotEmpty, 'the attempt to end');
    expect(download.results.single, WorldArchiveResult.ready);

    final (status, body) = await getTile('vector/6/34/23.pbf');
    expect(status, HttpStatus.ok);
    expect(body, contains('world'));
    expect(
      (await getTile('vector/7/69/46.pbf')).$1,
      HttpStatus.serviceUnavailable,
    );
    expect(File('${archiveFile().path}.part').existsSync(), isFalse);
    expect(server.requests, hasLength(1));

    // A second start over the same directory finds the file and asks nobody.
    final second = start();
    await emit(_wifi);
    await _until(() => second.results.isNotEmpty, 'the second attempt');
    expect(second.results.single, WorldArchiveResult.ready);
    expect(server.requests, hasLength(1));
  });

  test('leaving Wi-Fi aborts the request and Wi-Fi again resumes it', () async {
    server.stallAfter = 100;
    final download = start();

    await emit(_wifi);
    final partial = File('${archiveFile().path}.part');
    await _until(
      () => partial.existsSync() && partial.lengthSync() == 100,
      'the first bytes',
    );

    await emit(_metered);
    await _until(() => download.results.isNotEmpty, 'the request to abort');
    expect(download.results.single, WorldArchiveResult.progressed);
    expect(partial.lengthSync(), 100);
    expect(archiveFile().existsSync(), isFalse);
    await _until(() => server.abortedResponses > 0, 'the connection to close');

    server.stallAfter = null;
    await emit(_wifi);
    await _until(() => archiveFile().existsSync(), 'the world archive');
    expect(archiveFile().readAsBytesSync(), world);
    expect(server.requests.last.header('range'), 'bytes=100-');
    expect(download.attempts, 2);
  });

  test('a server without the archive changes nothing', () async {
    server.fixedStatus = HttpStatus.notFound;
    final download = start();

    await emit(_wifi);
    await _until(() => download.results.isNotEmpty, 'the attempt to end');

    expect(download.results.single, WorldArchiveResult.notNow);
    expect(server.requests, hasLength(1));
    expect(archiveFile().existsSync(), isFalse);
    expect(File('${archiveFile().path}.part').existsSync(), isFalse);
    expect(
      (await getTile('vector/6/34/23.pbf')).$1,
      HttpStatus.serviceUnavailable,
    );
  });
}
