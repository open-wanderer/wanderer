import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:objectbox/objectbox.dart';
import 'package:wanderer/entities/local_settings_entity.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/region/tile_proxy_provider.dart';
import 'package:wanderer/services/map_source_persistence.dart';
import 'package:wanderer/util/region/proxy_style_rewriter.dart';

/// Collects the URL-bearing string fields of a composed style — every source's
/// `tiles` entries + `url`, plus top-level `glyphs`/`sprite`. Deliberately
/// excludes `attribution` HTML, which legitimately carries `https://` links
/// (mirrors proxy_style_rewriter_test.dart's scheme-allowlist precedent).
List<String> _urlFields(Map<String, dynamic> style) {
  final urls = <String>[];
  final glyphs = style['glyphs'];
  final sprite = style['sprite'];
  if (glyphs is String) urls.add(glyphs);
  if (sprite is String) urls.add(sprite);

  final sources = style['sources'];
  if (sources is Map) {
    for (final source in sources.values) {
      if (source is! Map) continue;
      final url = source['url'];
      if (url is String) urls.add(url);
      final tiles = source['tiles'];
      if (tiles is List) {
        for (final t in tiles) {
          if (t is String) urls.add(t);
        }
      }
    }
  }
  return urls;
}

/// Holds one settings row and hands out a fresh copy on every read, like the
/// real box does.
class _SettingsBox extends Fake implements Box<LocalSettingsEntity> {
  LocalSettingsEntity? _row;

  @override
  List<LocalSettingsEntity> getAll() {
    final row = _row;
    if (row == null) return [];
    return [
      LocalSettingsEntity(
        themeMode: row.themeMode,
        mapStyleSourcesJson: row.mapStyleSourcesJson,
      ),
    ];
  }

  @override
  int put(LocalSettingsEntity object, {PutMode mode = PutMode.put}) {
    _row = object;
    return 1;
  }
}

class _FakeStore extends Fake implements Store {
  final _settings = _SettingsBox();

  @override
  Box<T> box<T>() => _settings as Box<T>;
}

/// What the server does with the request for the style sources.
enum _Server { answers, unreachable, silent }

class _SourcesAdapter implements HttpClientAdapter {
  _SourcesAdapter(this.server);

  final _Server server;
  final requests = <String>[];
  final _answer = Completer<void>();

  /// Lets a held answer through.
  void release() => _answer.complete();

  bool holdAnswer = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.path);
    switch (server) {
      case _Server.silent:
        return Completer<ResponseBody>().future;
      case _Server.unreachable:
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      case _Server.answers:
        if (holdAnswer) await _answer.future;
        return ResponseBody.fromString(
          jsonEncode(_fetched.toJson()),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
    }
  }

  @override
  void close({bool force = false}) {}
}

class _StubApi extends Api {
  _StubApi(this.adapter);

  final HttpClientAdapter adapter;

  @override
  Dio build() {
    final dio = Dio(BaseOptions(baseUrl: 'https://server.example/api/v1'));
    dio.httpClientAdapter = adapter;
    return dio;
  }
}

const _proxyBaseUrl = 'http://127.0.0.1:54321/secret';

const _stored = MapStyleSources(
  tileUrl: 'https://stored.example/{z}/{x}/{y}.pbf',
  glyphUrl: 'https://stored.example/{fontstack}/{range}.pbf',
  spriteUrl: 'https://stored.example/sprites',
);
const _fetched = MapStyleSources(
  tileUrl: 'https://fetched.example/{z}/{x}/{y}.pbf',
  glyphUrl: 'https://fetched.example/{fontstack}/{range}.pbf',
  spriteUrl: 'https://fetched.example/sprites',
);

({ProviderContainer container, _SourcesAdapter adapter, Store store}) _setup({
  required _Server server,
  required bool sourcesStored,
  String theme = 'light',
}) {
  final store = _FakeStore();
  store.box<LocalSettingsEntity>().put(
    LocalSettingsEntity(
      themeMode: theme,
      mapStyleSourcesJson: sourcesStored ? jsonEncode(_stored.toJson()) : '',
    ),
  );
  final adapter = _SourcesAdapter(server);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      objectBoxProvider.overrideWithValue(store),
      tileProxyBaseUrlProvider.overrideWithValue(_proxyBaseUrl),
      apiProvider.overrideWith(() => _StubApi(adapter)),
    ],
  );
  addTearDown(container.dispose);
  return (container: container, adapter: adapter, store: store);
}

Future<Map<String, dynamic>> _style(ProviderContainer container) async {
  // Every caller must get its style without the 10 s wait.
  final json = await container
      .read(mapStyleJsonProvider.future)
      .timeout(const Duration(seconds: 3));
  return jsonDecode(json) as Map<String, dynamic>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const proxyBaseUrl = 'http://127.0.0.1:54321';
  const assets = <String>[
    'assets/map/wanderer_light.json',
    'assets/map/wanderer_dark.json',
  ];

  group('shipped style assets composed through rewriteStyleForProxy', () {
    for (final asset in assets) {
      test('$asset — emits only loopback URL fields', () async {
        final raw = await rootBundle.loadString(asset);
        final decoded = jsonDecode(raw) as Map<String, dynamic>;

        final result = rewriteStyleForProxy(
          decoded,
          proxyBaseUrl: proxyBaseUrl,
        );

        // Vector tiles resolve through the loopback proxy.
        final protomaps = (result['sources'] as Map)['protomaps'] as Map;
        expect(protomaps['tiles'], <String>[
          '$proxyBaseUrl/vector/{z}/{x}/{y}.pbf',
        ]);

        // Glyphs + sprite resolve through the loopback proxy too.
        expect(result['glyphs'], startsWith('http://127.0.0.1:'));
        expect(result['sprite'], startsWith('http://127.0.0.1:'));

        // No shipped-asset sentinel token or live https:// endpoint survives
        // in any URL field — rewriteStyleForProxy overwrites every one.
        for (final url in _urlFields(result)) {
          expect(
            url.contains('__TILE_URL__') ||
                url.contains('__GLYPH_URL__') ||
                url.contains('__SPRITE_URL__'),
            isFalse,
            reason: 'unsubstituted sentinel leaked into $url',
          );
          expect(
            url.contains('https://'),
            isFalse,
            reason: 'live endpoint leaked into $url',
          );
        }
      });
    }
  });

  group('mapStyleJsonProvider', () {
    for (final theme in ['light', 'dark']) {
      test('$theme: every URL field points at the proxy', () async {
        final s = _setup(
          server: _Server.answers,
          sourcesStored: true,
          theme: theme,
        );

        final style = await _style(s.container);

        final urls = _urlFields(style);
        expect(urls, isNotEmpty);
        for (final url in urls) {
          expect(url, startsWith(_proxyBaseUrl));
        }
        expect(style['sprite'], '$_proxyBaseUrl/sprite/$theme');
      });
    }

    test('stored sources, server unreachable: resolves, one request', () async {
      final s = _setup(server: _Server.unreachable, sourcesStored: true);

      final style = await _style(s.container);
      await pumpEventQueue();

      expect(style['sprite'], '$_proxyBaseUrl/sprite/light');
      expect(s.adapter.requests, ['/map/style-sources']);
    });

    test(
      'stored sources, server never answers: resolves, one request',
      () async {
        final s = _setup(server: _Server.silent, sourcesStored: true);

        final style = await _style(s.container);
        await pumpEventQueue();

        expect(style['sprite'], '$_proxyBaseUrl/sprite/light');
        expect(s.adapter.requests, ['/map/style-sources']);
      },
    );

    test(
      'nothing stored, server answers: resolves after the answer was stored',
      () async {
        final s = _setup(server: _Server.answers, sourcesStored: false);
        s.adapter.holdAnswer = true;

        var resolved = false;
        final future = s.container.read(mapStyleJsonProvider.future).then((_) {
          resolved = true;
        });
        await pumpEventQueue();
        expect(resolved, isFalse, reason: 'must wait for the first answer');
        expect(readPersistedMapStyleSources(s.store), isNull);

        s.adapter.release();
        await future;

        expect(readPersistedMapStyleSources(s.store), _fetched);
        expect(s.adapter.requests, ['/map/style-sources']);
      },
    );

    test('nothing stored, request fails: resolves without an error', () async {
      final s = _setup(server: _Server.unreachable, sourcesStored: false);

      final style = await _style(s.container);
      await pumpEventQueue();

      expect(style['sprite'], '$_proxyBaseUrl/sprite/light');
      expect(s.container.read(mapStyleJsonProvider).hasError, isFalse);
      expect(s.adapter.requests, ['/map/style-sources']);
    });

    testWidgets('nothing stored, server never answers: resolves after 10 s', (
      tester,
    ) async {
      // Fills the bundle's cache, so the asset load below needs no file I/O.
      await tester.runAsync(() async {
        await rootBundle.loadString(assets.first);
      });
      final s = _setup(server: _Server.silent, sourcesStored: false);

      var resolved = false;
      s.container.read(mapStyleJsonProvider.future).then((_) {
        resolved = true;
      });

      // The cached asset future completes in the real zone, which only runs
      // while the test yields to the real event loop.
      Future<void> settle() async {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }

      await tester.pump(const Duration(seconds: 9));
      await settle();
      expect(resolved, isFalse);

      await tester.pump(const Duration(seconds: 2));
      await settle();
      expect(resolved, isTrue);
      expect(s.adapter.requests, ['/map/style-sources']);
    });

    test('a theme change gives the style of the other theme', () async {
      final s = _setup(server: _Server.answers, sourcesStored: true);

      final light = await _style(s.container);
      await s.container
          .read(localSettingsProvider.notifier)
          .setThemeMode(ThemeMode.dark);
      final dark = await _style(s.container);
      await pumpEventQueue();

      expect(light['sprite'], '$_proxyBaseUrl/sprite/light');
      expect(dark['sprite'], '$_proxyBaseUrl/sprite/dark');
      expect(s.adapter.requests, ['/map/style-sources']);
    });
  });
}
