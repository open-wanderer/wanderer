import 'dart:convert';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/map_cluster_search_provider.dart';
import 'package:wanderer/provider/trail/map_trail_search_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';

/// What the search endpoints do. The status endpoint of the filter always
/// answers.
enum _Search { answers, connectionLost, serverError }

class _SearchAdapter implements HttpClientAdapter {
  _Search search = _Search.answers;
  final searches = <String>[];

  ResponseBody _json(Object body, [int status = 200]) =>
      ResponseBody.fromString(
        jsonEncode(body),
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
    final path = options.uri.path;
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

    searches.add(path);
    switch (search) {
      case _Search.connectionLost:
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      case _Search.serverError:
        return _json({'message': 'broken'}, 500);
      case _Search.answers:
        return path.endsWith('/cluster')
            ? _json({'type': 'FeatureCollection', 'features': <Object>[]})
            : _json({'hits': <Object>[]});
    }
  }

  @override
  void close({bool force = false}) {}
}

class _MemoryCookieStorage implements Storage {
  @override
  Future<void> init(bool persistSession, bool ignoreExpires) async {}

  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> delete(String key) async {}

  @override
  Future<void> deleteAll(List<String> keys) async {}
}

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

const _bounds = LngLatBounds(
  longitudeWest: 10.0,
  latitudeSouth: 46.0,
  longitudeEast: 12.0,
  latitudeNorth: 48.0,
);

/// A search provider as the two map providers offer it.
class _Provider {
  _Provider(this.name, this.read, this.start);

  final String name;
  final AsyncValue<Object?> Function(ProviderContainer) read;
  final void Function(ProviderContainer) start;
}

final _providers = [
  _Provider(
    'trail list',
    (c) => c.read(mapTrailSearchProvider(authorId: null, filterId: 'map')),
    (c) => c
        .read(mapTrailSearchProvider(authorId: null, filterId: 'map').notifier)
        .searchInBounds(_bounds),
  ),
  _Provider(
    'clusters',
    (c) => c.read(mapClusterSearchProvider(authorId: null, filterId: 'map')),
    (c) => c
        .read(
          mapClusterSearchProvider(authorId: null, filterId: 'map').notifier,
        )
        .searchInBounds(_bounds, 12),
  ),
];

Future<({ProviderContainer container, _SearchAdapter adapter})> _open(
  WidgetTester tester,
) async {
  final adapter = _SearchAdapter();
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      cookieJarProvider.overrideWithValue(
        PersistCookieJar(storage: _MemoryCookieStorage()),
      ),
      authProvider.overrideWith(_StubAuth.new),
    ],
  );
  addTearDown(container.dispose);
  container.read(apiProvider.notifier).updateBaseUrl('https://server.example');
  container.read(apiProvider).httpClientAdapter = adapter;

  container.read(trailFilterProvider('map'));
  container.read(mapTrailSearchProvider(authorId: null, filterId: 'map'));
  container.read(mapClusterSearchProvider(authorId: null, filterId: 'map'));
  // The filter's answer counts as a sign of life, so it must be in before a
  // test sets the status itself.
  while (!container.read(trailFilterProvider('map')).hasValue) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  return (container: container, adapter: adapter);
}

/// Lets the 400 ms debounce of a started search pass and the search finish.
Future<void> _settle(WidgetTester tester) =>
    tester.pump(const Duration(milliseconds: 500));

void main() {
  for (final provider in _providers) {
    group(provider.name, () {
      testWidgets('offline nothing is requested and the state stays', (
        tester,
      ) async {
        final t = await _open(tester);
        t.container.read(onlineStatusProvider.notifier).markOffline();

        provider.start(t.container);
        await _settle(tester);

        expect(t.adapter.searches, isEmpty);
        expect(provider.read(t.container).isLoading, isFalse);
        expect(provider.read(t.container).hasError, isFalse);
      });

      testWidgets('a request that fails as the connection drops leaves no '
          'error', (tester) async {
        final t = await _open(tester);
        t.adapter.search = _Search.connectionLost;

        provider.start(t.container);
        await _settle(tester);

        expect(t.adapter.searches, hasLength(1));
        expect(t.container.read(onlineStatusProvider), isFalse);
        expect(provider.read(t.container).hasError, isFalse);
        expect(provider.read(t.container).isLoading, isTrue);
      });

      testWidgets('the search after the reconnect replaces the loading state', (
        tester,
      ) async {
        final t = await _open(tester);
        t.adapter.search = _Search.connectionLost;
        provider.start(t.container);
        await _settle(tester);

        t.adapter.search = _Search.answers;
        t.container.read(onlineStatusProvider.notifier).markOnline();
        provider.start(t.container);
        await _settle(tester);

        expect(provider.read(t.container).isLoading, isFalse);
        expect(provider.read(t.container).hasValue, isTrue);
      });

      testWidgets('a server error while online is an error', (tester) async {
        final t = await _open(tester);
        t.adapter.search = _Search.serverError;

        provider.start(t.container);
        await _settle(tester);

        expect(t.container.read(onlineStatusProvider), isTrue);
        expect(provider.read(t.container).hasError, isTrue);
      });
    });
  }
}
