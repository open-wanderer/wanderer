import 'dart:async';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/glyph_sprite_cache_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/util/region/map_cache_check.dart';
import 'package:wanderer/util/region/map_cache_path.dart';

import '../services/glyph_test_server.dart';
import '../util/region/map_cache_test_files.dart';
import 'world_map_test_support.dart';

/// Sources that answer from memory; the first [failures] builds throw.
class _Sources extends MapStyleSourcesNotifier {
  _Sources(this.value, {this.failures = 0});

  final MapStyleSources value;
  final int failures;
  int builds = 0;

  @override
  Future<MapStyleSources> build() async {
    if (++builds <= failures) throw StateError('no sources');
    return value;
  }
}

class _SilentSources extends MapStyleSourcesNotifier {
  @override
  Future<MapStyleSources> build() => Completer<MapStyleSources>().future;
}

class _ImpatientCache extends GlyphSpriteCache {
  @override
  Duration get fileTimeout => const Duration(milliseconds: 300);
}

MapStyleSources _sourcesFor(GlyphTestServer server, [String prefix = '/v1']) {
  final addresses = server.addresses(prefix);
  return MapStyleSources(
    tileUrl: 'https://tiles.example.test/{z}/{x}/{y}',
    glyphUrl: addresses.glyphUrl,
    spriteUrl: addresses.spriteUrl,
  );
}

/// Every address the job list covers, as the server sees it.
List<String> _allPaths(String prefix) => [
  for (final stack in allowedFontstacks)
    for (var i = 0; i < 256; i++) GlyphTestServer.glyphPath(prefix, stack, i),
  for (final variant in ['light', 'dark'])
    for (final suffix in ['.json', '.png', '@2x.json', '@2x.png'])
      GlyphTestServer.spritePath(prefix, '$variant$suffix'),
];

bool _served(String path) {
  final range = RegExp(r'/(\d+)-\d+\.pbf$').firstMatch(path);
  return range == null || GlyphTestServer.hasRange(int.parse(range[1]!) ~/ 256);
}

void _copy(Directory from, Directory to) {
  to.createSync(recursive: true);
  for (final entity in from.listSync()) {
    final target = p.join(to.path, p.basename(entity.path));
    if (entity is Directory) {
      _copy(entity, Directory(target));
    } else if (entity is File) {
      entity.copySync(target);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GlyphTestServer server;
  late Directory finished;
  late Directory documents;
  late bool firstPassResult;
  late List<String> firstPassRequests;
  final containers = <ProviderContainer>[];

  String cacheRoot() => p.join(documents.path, 'map_cache');
  File marker() => File(p.join(cacheRoot(), 'glyphs', '.complete'));

  /// Where the file for a server path lives on the device.
  String localFor(String path) {
    final glyph = RegExp(r'/glyphs/([^/]+)/(\d+-\d+\.pbf)$').firstMatch(path);
    if (glyph != null) {
      return p.join(
        cacheRoot(),
        'glyphs',
        Uri.decodeComponent(glyph.group(1)!),
        glyph.group(2),
      );
    }
    return p.join(cacheRoot(), 'sprite', path.split('/').last);
  }

  Set<String> knownMisses() {
    final file = File(p.join(cacheRoot(), 'glyphs', '.missing-urls.txt'));
    if (!file.existsSync()) return {};
    return file
        .readAsLinesSync()
        .where((line) => line.isNotEmpty)
        .map((url) => Uri.parse(url).path)
        .toSet();
  }

  /// The paths a pass has to ask for with the files now on disk.
  Set<String> stillToAsk(String prefix) {
    final misses = knownMisses();
    return {
      for (final path in _allPaths(prefix))
        if (!File(localFor(path)).existsSync() && !misses.contains(path)) path,
    };
  }

  ProviderContainer containerFor(
    MapStyleSourcesNotifier sources, {
    GlyphSpriteCache Function()? cache,
  }) {
    final container = ProviderContainer(
      overrides: [
        cookieJarProvider.overrideWithValue(
          PersistCookieJar(storage: MemoryCookieStorage()),
        ),
        mapStyleSourcesProvider.overrideWith(() => sources),
        if (cache != null) glyphSpriteCacheProvider.overrideWith(cache),
      ],
    );
    containers.add(container);
    return container;
  }

  Future<bool> warm(ProviderContainer container, {CancelToken? token}) =>
      container
          .read(glyphSpriteCacheProvider.notifier)
          .warm(cancelToken: token);

  /// Everything the server has is on disk and whole, everything it lacks is
  /// remembered, and the marker is there.
  void expectCompleteSet(String prefix) {
    final misses = knownMisses();
    for (final path in _allPaths(prefix)) {
      final file = File(localFor(path));
      if (_served(path)) {
        expect(file.existsSync(), isTrue, reason: path);
      } else {
        expect(file.existsSync(), isFalse, reason: path);
        expect(misses, contains(path));
      }
    }
    expect(removeIncompleteMapCacheFiles(cacheRoot()), 0);
    expect(marker().existsSync(), isTrue);
  }

  /// Puts a complete set on the device, by default without its marker.
  void seedFinishedSet({bool withMarker = false}) {
    _copy(
      Directory(p.join(finished.path, 'map_cache')),
      Directory(cacheRoot()),
    );
    if (!withMarker) marker().deleteSync();
  }

  /// Seeds the finished set without its marker and removes every file the
  /// server serves for two font stacks and one icon file. Returns their paths.
  List<String> seedWithGaps() {
    seedFinishedSet();
    final gaps = [
      for (final stack in ['Noto Sans Regular', 'Noto Sans Medium'])
        for (var i = 0; i < 256; i += 4)
          GlyphTestServer.glyphPath('/v1', stack, i),
      GlyphTestServer.spritePath('/v1', 'dark.png'),
    ];
    for (final path in gaps) {
      File(localFor(path)).deleteSync();
    }
    return gaps;
  }

  setUpAll(() async {
    HttpOverrides.global = null;
    server = await GlyphTestServer.start();
    finished = Directory.systemTemp.createTempSync('glyph_cache_finished_');
    PathProviderPlatform.instance = FakePathProvider(finished.path);
    final container = containerFor(_Sources(_sourcesFor(server)));
    firstPassResult = await warm(container);
    firstPassRequests = List.of(server.requests);
    container.dispose();
    containers.clear();
  });

  tearDownAll(() async {
    await server.close();
    finished.deleteSync(recursive: true);
  });

  setUp(() {
    documents = Directory.systemTemp.createTempSync('glyph_cache_');
    PathProviderPlatform.instance = FakePathProvider(documents.path);
    server.reset();
  });

  tearDown(() {
    for (final container in containers) {
      container.dispose();
    }
    containers.clear();
    if (documents.path != finished.path) documents.deleteSync(recursive: true);
  });

  test('a first pass leaves every file, every 404 remembered and the marker; '
      'a second pass and a new container send no request', () async {
    // The first pass ran once for the whole file, into `finished`.
    documents.deleteSync(recursive: true);
    documents = finished;
    PathProviderPlatform.instance = FakePathProvider(finished.path);

    expect(firstPassResult, isTrue);
    expect(firstPassRequests, hasLength(1032));
    expect(firstPassRequests.toSet(), hasLength(1032));
    expectCompleteSet('/v1');

    final container = containerFor(_Sources(_sourcesFor(server)));
    expect(await warm(container), isTrue);
    expect(server.requests, isEmpty);

    // With the marker in place the files are not looked at again.
    final trusted = GlyphTestServer.glyphPath('/v1', 'Noto Sans Regular', 0);
    final bytes = File(localFor(trusted)).readAsBytesSync();
    File(localFor(trusted)).deleteSync();
    expect(await warm(container), isTrue);
    expect(server.requests, isEmpty);
    File(localFor(trusted)).writeAsBytesSync(bytes);

    final again = containerFor(_Sources(_sourcesFor(server)));
    expect(await warm(again), isTrue);
    expect(server.requests, isEmpty);
  });

  test(
    'a token cancelled in the middle ends the pass without a marker and '
    'leaves only whole files; the next pass asks for what is missing',
    () async {
      final gaps = seedWithGaps();
      final container = containerFor(_Sources(_sourcesFor(server)));
      final token = CancelToken();
      server.onRequest = (_) {
        if (server.requests.length == 40) token.cancel();
      };

      expect(await warm(container, token: token), isFalse);

      expect(server.requests.length, lessThan(100));
      expect(marker().existsSync(), isFalse);
      expect(removeIncompleteMapCacheFiles(cacheRoot()), 0);
      final expected = stillToAsk('/v1');
      expect(expected, isNotEmpty);
      expect(expected.length, lessThan(gaps.length));

      final before = server.requests.length;
      server.onRequest = null;
      expect(await warm(container), isTrue);

      expect(server.requests.skip(before).toSet(), expected);
      expect(server.requests.length - before, expected.length);
      expectCompleteSet('/v1');
    },
  );

  test('a file of an earlier version that is cut off or a page is found and '
      'fetched again', () async {
    seedFinishedSet();
    final glyph = GlyphTestServer.glyphPath('/v1', 'Noto Sans Regular', 0);
    final sprite = GlyphTestServer.spritePath('/v1', 'light.json');
    final leftover = File('${localFor(glyph)}$mapCacheTempSuffix');
    File(localFor(glyph)).writeAsBytesSync([0x0A, 0x7F, 1, 2, 3]);
    File(localFor(sprite)).writeAsBytesSync(htmlPage());
    leftover.writeAsBytesSync([1, 2, 3]);

    final container = containerFor(_Sources(_sourcesFor(server)));
    expect(await warm(container), isTrue);

    expect(server.requests, unorderedEquals([glyph, sprite]));
    expect(leftover.existsSync(), isFalse);
    expectCompleteSet('/v1');
  });

  test('an answer that is a cut file or an HTML page is not stored and the '
      'pass reports it', () async {
    seedFinishedSet();
    final paths = [
      GlyphTestServer.glyphPath('/v1', 'Noto Sans Medium', 4),
      GlyphTestServer.glyphPath('/v1', 'Noto Sans Italic', 8),
      GlyphTestServer.spritePath('/v1', 'dark@2x.png'),
      GlyphTestServer.spritePath('/v1', 'light.json'),
    ];
    for (final path in paths) {
      File(localFor(path)).deleteSync();
    }
    server.faults
      ..[paths[0]] = GlyphFault.truncated
      ..[paths[1]] = GlyphFault.html
      ..[paths[2]] = GlyphFault.truncated
      ..[paths[3]] = GlyphFault.html;
    final container = containerFor(_Sources(_sourcesFor(server)));

    expect(await warm(container), isFalse);

    expect(server.requests, unorderedEquals(paths));
    for (final path in paths) {
      expect(File(localFor(path)).existsSync(), isFalse, reason: path);
      expect(
        File('${localFor(path)}$mapCacheTempSuffix').existsSync(),
        isFalse,
      );
    }
    expect(marker().existsSync(), isFalse);
    expect(removeIncompleteMapCacheFiles(cacheRoot()), 0);
  });

  test('single files that fail do not stop the pass, which reports it and '
      'writes no marker; a later pass fetches only them', () async {
    final gaps = seedWithGaps();
    final failing = [
      GlyphTestServer.glyphPath('/v1', 'Noto Sans Regular', 0),
      GlyphTestServer.glyphPath('/v1', 'Noto Sans Medium', 100),
      GlyphTestServer.spritePath('/v1', 'dark.png'),
    ];
    for (final path in failing) {
      server.faults[path] = GlyphFault.error;
    }
    final container = containerFor(_Sources(_sourcesFor(server)));

    expect(await warm(container), isFalse);

    expect(server.requests, unorderedEquals(gaps));
    expect(marker().existsSync(), isFalse);
    expect(stillToAsk('/v1'), failing.toSet());

    server.faults.clear();
    final before = server.requests.length;
    expect(await warm(container), isTrue);
    expect(server.requests.skip(before).toSet(), failing.toSet());
    expectCompleteSet('/v1');
  });

  test('a host that closes every connection ends the pass after a few '
      'requests', () async {
    server.dropConnections = true;
    final container = containerFor(_Sources(_sourcesFor(server)));

    expect(await warm(container), isFalse);

    expect(server.requests.length, lessThanOrEqualTo(16));
    expect(marker().existsSync(), isFalse);
  });

  test('failed files that are separated by files already on disk still add '
      'up', () async {
    seedFinishedSet();
    for (var i = 0; i < 256; i += 4) {
      File(localFor(GlyphTestServer.glyphPath('/v1', 'Noto Sans Regular', i)))
          .deleteSync();
    }
    server.dropConnections = true;
    final container = containerFor(_Sources(_sourcesFor(server)));

    expect(await warm(container), isFalse);

    expect(server.requests.length, lessThanOrEqualTo(16));
  });

  test('cancelling the token aborts a file that stalls at once', () async {
    seedFinishedSet();
    final stalled = GlyphTestServer.glyphPath('/v1', 'Noto Sans Regular', 0);
    File(localFor(stalled)).deleteSync();
    server.faults[stalled] = GlyphFault.stall;
    final token = CancelToken();
    server.onRequest = (_) => token.cancel();
    final container = containerFor(_Sources(_sourcesFor(server)));

    final watch = Stopwatch()..start();
    expect(await warm(container, token: token), isFalse);

    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(
      File('${localFor(stalled)}$mapCacheTempSuffix').existsSync(),
      isFalse,
    );
  });

  test('a pass without a token ends when the shared client cancels its '
      'pending requests', () async {
    seedFinishedSet();
    final stalled = GlyphTestServer.glyphPath('/v1', 'Noto Sans Regular', 0);
    File(localFor(stalled)).deleteSync();
    server.faults[stalled] = GlyphFault.stall;
    final container = containerFor(_Sources(_sourcesFor(server)));
    server.onRequest = (_) =>
        container.read(apiProvider.notifier).cancelPendingRequests();

    final watch = Stopwatch()..start();
    expect(await warm(container), isFalse);

    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });

  test('a host that refuses connections ends the pass without an '
      'exception', () async {
    final gone = await GlyphTestServer.start();
    final sources = _sourcesFor(gone);
    await gone.close();
    final container = containerFor(_Sources(sources));

    expect(await warm(container), isFalse);
    expect(marker().existsSync(), isFalse);
  });

  test('a file that stalls fails after its timeout while the others '
      'finish', () async {
    seedFinishedSet();
    final stalled = GlyphTestServer.glyphPath('/v1', 'Noto Sans Regular', 0);
    File(localFor(stalled)).deleteSync();
    server.faults[stalled] = GlyphFault.stall;
    final container = containerFor(
      _Sources(_sourcesFor(server)),
      cache: _ImpatientCache.new,
    );

    final watch = Stopwatch()..start();
    expect(await warm(container), isFalse);

    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
    expect(server.requests, [stalled]);
    expect(stillToAsk('/v1'), {stalled});
    expect(marker().existsSync(), isFalse);
    expect(
      File('${localFor(stalled)}$mapCacheTempSuffix').existsSync(),
      isFalse,
    );
  });

  test('another address after a finished set: the marker no longer counts and '
      'the missing files come from the new address', () async {
    seedFinishedSet(withMarker: true);
    final removed = GlyphTestServer.glyphPath('/v2', 'Noto Sans Medium', 4);
    File(localFor(GlyphTestServer.glyphPath('/v1', 'Noto Sans Medium', 4)))
        .deleteSync();
    final unchanged = containerFor(_Sources(_sourcesFor(server)));
    expect(await warm(unchanged), isTrue);
    expect(server.requests, isEmpty);

    final moved = containerFor(_Sources(_sourcesFor(server, '/v2')));
    expect(await warm(moved), isTrue);

    expect(server.requests, contains(removed));
    expect(server.requests.every((path) => path.startsWith('/v2/')), isTrue);
    expect(server.requests.length, 1 + 768);
    expect(File(localFor(removed)).existsSync(), isTrue);
    expect(marker().readAsStringSync(), contains('/v2/'));
  });

  test('a pass without a token that waits behind a pass with a token still '
      'runs to the end when that token is cancelled', () async {
    seedFinishedSet();
    final missing = [
      for (var i = 1; i <= 30; i++)
        GlyphTestServer.glyphPath('/v1', 'Noto Sans Regular', i * 4),
    ];
    for (final path in missing) {
      File(localFor(path)).deleteSync();
    }
    final container = containerFor(_Sources(_sourcesFor(server)));
    final token = CancelToken();
    server.onRequest = (_) {
      if (server.requests.length == 5) token.cancel();
    };

    final first = warm(container, token: token);
    final second = warm(container);

    expect(await first, isFalse);
    expect(await second, isTrue);
    expect(stillToAsk('/v1'), isEmpty);
    expectCompleteSet('/v1');
  });

  test('unknown sources end the pass with false and no request', () async {
    final sources = _Sources(_sourcesFor(server), failures: 99);
    final container = containerFor(sources);

    expect(await warm(container), isFalse);
    expect(await warm(container), isFalse);

    expect(sources.builds, 2);
    expect(server.requests, isEmpty);
  });

  test('sources that failed earlier are asked for again; known sources cause '
      'no new request', () async {
    seedFinishedSet();
    final missing = [
      GlyphTestServer.glyphPath('/v1', 'Noto Sans Medium', 4),
      GlyphTestServer.spritePath('/v1', 'light@2x.png'),
    ];
    for (final path in missing) {
      File(localFor(path)).deleteSync();
    }
    final sources = _Sources(_sourcesFor(server), failures: 1);
    final container = containerFor(sources);

    expect(await warm(container), isFalse);
    expect(sources.builds, 1);
    expect(server.requests, isEmpty);

    expect(await warm(container), isTrue);
    expect(sources.builds, 2);
    expect(server.requests, unorderedEquals(missing));
    expectCompleteSet('/v1');

    expect(await warm(container), isTrue);
    expect(await warm(container), isTrue);
    expect(sources.builds, 2);
  });

  testWidgets('a server that never answers the request for the sources ends '
      'the pass after 10 seconds, and a pass queued behind it ends too', (
    tester,
  ) async {
    final container = containerFor(_SilentSources());
    bool? first;
    bool? second;
    final cache = container.read(glyphSpriteCacheProvider.notifier);
    cache.warm().then((value) => first = value);
    cache.warm().then((value) => second = value);

    await tester.pump(const Duration(seconds: 9));
    expect(first, isNull);
    await tester.pump(const Duration(seconds: 1));
    expect(first, isFalse);
    expect(second, isNull);

    await tester.pump(const Duration(seconds: 10));
    expect(second, isFalse);
  });
}
