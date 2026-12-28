import 'dart:async';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/util/connectivity.dart';

/// In-memory cookie storage — `cookie_jar` ships only a `FileStorage`, and
/// these tests must not touch disk. Only exists to satisfy the
/// `cookieJarProvider` override that `apiProvider` depends on; no cookie is
/// ever read or written here.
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

DioException _exception({
  required DioExceptionType type,
  Object? error,
  int? statusCode,
}) {
  final requestOptions = RequestOptions(path: '/health');
  return DioException(
    requestOptions: requestOptions,
    type: type,
    error: error,
    response: statusCode == null
        ? null
        : Response(requestOptions: requestOptions, statusCode: statusCode),
  );
}

/// Answers every request with [status] and an empty JSON body — the probe only
/// ever looks at the status code.
class _StatusAdapter implements HttpClientAdapter {
  _StatusAdapter(this.status);

  final int status;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString('{}', status);

  @override
  void close({bool force = false}) {}
}

/// Never reaches a server: throws a genuine transport-level failure of [type],
/// the shape `isConnectionFailure` is meant to recognise.
class _FailingAdapter implements HttpClientAdapter {
  _FailingAdapter(this.type);

  final DioExceptionType type;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => throw DioException(requestOptions: options, type: type);

  @override
  void close({bool force = false}) {}
}

/// Counts the requests it receives and answers through [inner]. While [gate]
/// is set, answers wait for it.
class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.inner);

  HttpClientAdapter inner;
  Completer<void>? gate;
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    await gate?.future;
    return inner.fetch(options, requestStream, cancelFuture);
  }

  @override
  void close({bool force = false}) {}
}

/// Never answers; ends with the cancel exception once the request is
/// cancelled, as the real transport does.
class _CancellableAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await cancelFuture;
    throw DioException.requestCancelled(
      requestOptions: options,
      reason: 'cancelled',
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _probeDio(HttpClientAdapter adapter) {
  final dio = Dio(BaseOptions(baseUrl: 'https://server.example/api/v1'));
  dio.httpClientAdapter = adapter;
  return dio;
}

/// A container holding the REAL `apiProvider` (interceptors included) with its
/// transport stubbed and a real server URL applied, so the online-status
/// interceptor can be exercised end to end.
ProviderContainer _apiContainer(HttpClientAdapter adapter) {
  final container = ProviderContainer(
    overrides: [
      cookieJarProvider.overrideWithValue(
        PersistCookieJar(storage: _MemoryCookieStorage()),
      ),
    ],
  );
  container.read(apiProvider.notifier).updateBaseUrl('https://server.example');
  container.read(apiProvider).httpClientAdapter = adapter;
  return container;
}

/// One of the ~1000 glyph URLs the shared client fetches on a fresh install.
/// Third-party host by default (`MAP_ASSETS_URL` unset on the server).
const _thirdPartyUrl =
    'https://protomaps.github.io/basemaps-assets/fonts/Noto%20Sans%20Regular/0-255.pbf';

void main() {
  group('isConnectionFailure', () {
    test('true for connectionError', () {
      expect(
        isConnectionFailure(
          _exception(type: DioExceptionType.connectionError),
        ),
        isTrue,
      );
    });

    test('true for connectionTimeout', () {
      expect(
        isConnectionFailure(
          _exception(type: DioExceptionType.connectionTimeout),
        ),
        isTrue,
      );
    });

    test('true for unknown wrapping a SocketException', () {
      expect(
        isConnectionFailure(
          _exception(
            type: DioExceptionType.unknown,
            error: const SocketException('no route to host'),
          ),
        ),
        isTrue,
      );
    });

    test('false for unknown when error is not a SocketException', () {
      expect(
        isConnectionFailure(
          _exception(type: DioExceptionType.unknown, error: 'boom'),
        ),
        isFalse,
      );
    });

    for (final status in [404, 422, 500, 503]) {
      test('false for badResponse at $status — a server answered', () {
        expect(
          isConnectionFailure(
            _exception(
              type: DioExceptionType.badResponse,
              statusCode: status,
            ),
          ),
          isFalse,
        );
      });
    }

    test('false for badCertificate', () {
      expect(
        isConnectionFailure(
          _exception(type: DioExceptionType.badCertificate),
        ),
        isFalse,
      );
    });

    test('false for cancel', () {
      expect(
        isConnectionFailure(_exception(type: DioExceptionType.cancel)),
        isFalse,
      );
    });
  });

  group('OnlineStatus notifier', () {
    test('build() returns true (optimistic default)', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(onlineStatusProvider), isTrue);
    });

    test('markOffline() then markOnline() flips state as expected', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container.read(onlineStatusProvider.notifier).markOffline();
      expect(container.read(onlineStatusProvider), isFalse);

      container.read(onlineStatusProvider.notifier).markOnline();
      expect(container.read(onlineStatusProvider), isTrue);
    });

    test(
      'refresh() does not probe (or report offline) while the api client is '
      'still on the placeholder host',
      () async {
        final container = ProviderContainer(
          overrides: [
            cookieJarProvider.overrideWithValue(
              PersistCookieJar(storage: _MemoryCookieStorage()),
            ),
          ],
        );
        addTearDown(container.dispose);

        // The cold-start ordering: main.dart seeds the status before
        // Auth.build() has applied a real server URL. Probing here would hit a
        // host that cannot resolve and mark the app offline on every launch.
        expect(container.read(apiProvider.notifier).isConfigured, isFalse);

        await expectLater(
          container.read(onlineStatusProvider.notifier).refresh(),
          completion(isTrue),
        );
        expect(container.read(onlineStatusProvider), isTrue);
      },
    );

    test('isBackendReachable: 200 is online', () async {
      expect(await isBackendReachable(_probeDio(_StatusAdapter(200))), isTrue);
    });

    test(
      'isBackendReachable: 404 is ONLINE — a server without the /health route '
      'still answered',
      () async {
        expect(
          await isBackendReachable(_probeDio(_StatusAdapter(404))),
          isTrue,
        );
      },
    );

    test('isBackendReachable: 500 is online — the far end answered', () async {
      expect(await isBackendReachable(_probeDio(_StatusAdapter(500))), isTrue);
    });

    test(
      'isBackendReachable: 503 is offline — /health says the database is down',
      () async {
        expect(
          await isBackendReachable(_probeDio(_StatusAdapter(503))),
          isFalse,
        );
      },
    );

    for (final type in [
      DioExceptionType.connectionError,
      DioExceptionType.connectionTimeout,
    ]) {
      test('isBackendReachable: $type is offline — nothing answered', () async {
        expect(
          await isBackendReachable(_probeDio(_FailingAdapter(type))),
          isFalse,
        );
      });
    }

    test(
      'isBackendReachable: badCertificate is online — a TLS handshake means '
      'the far end responded',
      () async {
        expect(
          await isBackendReachable(
            _probeDio(_FailingAdapter(DioExceptionType.badCertificate)),
          ),
          isTrue,
        );
      },
    );
  });

  group('online-status interceptor host gating', () {
    test('a failed BACKEND request marks the app offline', () async {
      final container = _apiContainer(
        _FailingAdapter(DioExceptionType.connectionError),
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(apiProvider).get('/trail'),
        throwsA(isA<DioException>()),
      );
      expect(container.read(onlineStatusProvider), isFalse);
    });

    test(
      'a failed THIRD-PARTY request leaves the status alone — the glyph/sprite '
      'warm must not report the backend down',
      () async {
        final container = _apiContainer(
          _FailingAdapter(DioExceptionType.connectionError),
        );
        addTearDown(container.dispose);

        await expectLater(
          container.read(apiProvider).get(_thirdPartyUrl),
          throwsA(isA<DioException>()),
        );
        expect(container.read(onlineStatusProvider), isTrue);
      },
    );

    test('a successful BACKEND response marks the app online', () async {
      final container = _apiContainer(_StatusAdapter(200));
      addTearDown(container.dispose);

      container.read(onlineStatusProvider.notifier).markOffline();
      await container.read(apiProvider).get('/trail');
      expect(container.read(onlineStatusProvider), isTrue);
    });

    test(
      'a successful THIRD-PARTY response does not clear an offline status — it '
      'says nothing about the backend',
      () async {
        final container = _apiContainer(_StatusAdapter(200));
        addTearDown(container.dispose);

        container.read(onlineStatusProvider.notifier).markOffline();
        await container.read(apiProvider).get(_thirdPartyUrl);
        expect(container.read(onlineStatusProvider), isFalse);
      },
    );

    for (final online in [false, true]) {
      test('a cancelled BACKEND request leaves the status at $online', () async {
        final container = _apiContainer(_CancellableAdapter());
        addTearDown(container.dispose);
        final status = container.read(onlineStatusProvider.notifier);
        online ? status.markOnline() : status.markOffline();

        final token = CancelToken();
        final request = container.read(apiProvider).get(
          '/trail',
          cancelToken: token,
        );
        token.cancel();

        await expectLater(
          request,
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.cancel,
            ),
          ),
        );
        expect(container.read(onlineStatusProvider), online);
      });
    }

    test(
      'a failure against the placeholder host leaves the status alone',
      () async {
        final container = ProviderContainer(
          overrides: [
            cookieJarProvider.overrideWithValue(
              PersistCookieJar(storage: _MemoryCookieStorage()),
            ),
          ],
        );
        addTearDown(container.dispose);
        // No updateBaseUrl: still on kUnconfiguredApiHost, as on a cold start
        // before Auth.build() applies the real server URL.
        container.read(apiProvider).httpClientAdapter = _FailingAdapter(
          DioExceptionType.connectionError,
        );

        await expectLater(
          container.read(apiProvider).get('/trail'),
          throwsA(isA<DioException>()),
        );
        expect(container.read(onlineStatusProvider), isTrue);
      },
    );
  });

  group('OnlineStatus checks', () {
    /// A container whose server is answered by [adapter], with the check
    /// pause measured on the test's fake clock.
    ProviderContainer container(
      WidgetTester tester,
      _RecordingAdapter adapter,
    ) {
      final c = _apiContainer(adapter);
      addTearDown(c.dispose);
      c.read(onlineStatusProvider.notifier).now = tester.binding.clock.now;
      return c;
    }

    /// Runs what a request needs to reach the adapter and to come back, without
    /// moving the clock.
    Future<void> flush(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
    }

    _RecordingAdapter unreachable() =>
        _RecordingAdapter(_FailingAdapter(DioExceptionType.connectionError));

    /// A container still on the placeholder host, as on a cold start.
    ProviderContainer unconfigured(_RecordingAdapter adapter) {
      final c = ProviderContainer(
        overrides: [
          cookieJarProvider.overrideWithValue(
            PersistCookieJar(storage: _MemoryCookieStorage()),
          ),
        ],
      );
      addTearDown(c.dispose);
      c.read(apiProvider).httpClientAdapter = adapter;
      return c;
    }

    testWidgets('two refresh() at once share one request and its result', (
      tester,
    ) async {
      final adapter = _RecordingAdapter(_StatusAdapter(200))
        ..gate = Completer<void>();
      final status = container(
        tester,
        adapter,
      ).read(onlineStatusProvider.notifier);

      final results = <bool>[];
      status.refresh().then(results.add);
      status.refresh().then(results.add);
      await flush(tester);
      adapter.gate!.complete();
      await flush(tester);

      expect(adapter.requests, 1);
      expect(results, [true, true]);
    });

    testWidgets('the answer of a check sets the status', (tester) async {
      final adapter = _RecordingAdapter(_StatusAdapter(200));
      final c = container(tester, adapter);
      c.read(onlineStatusProvider.notifier).markOffline();

      c.read(onlineStatusProvider.notifier).recheckAfterNetworkChange();
      await flush(tester);

      expect(c.read(onlineStatusProvider), isTrue);
    });

    group('after the map moved', () {
      testWidgets('no request while online', (tester) async {
        final adapter = unreachable();
        final c = container(tester, adapter);

        c.read(onlineStatusProvider.notifier).recheckAfterMapMoved();
        await flush(tester);

        expect(adapter.requests, 0);
      });

      testWidgets('one request at a time, ten seconds apart', (tester) async {
        final adapter = unreachable()..gate = Completer<void>();
        final c = container(tester, adapter);
        final status = c.read(onlineStatusProvider.notifier)..markOffline();

        status.recheckAfterMapMoved();
        await flush(tester);
        status.recheckAfterMapMoved();
        await flush(tester);
        expect(adapter.requests, 1, reason: 'a check is running');

        adapter.gate!.complete();
        await flush(tester);
        status.recheckAfterMapMoved();
        await tester.pump(const Duration(seconds: 9));
        status.recheckAfterMapMoved();
        await flush(tester);
        expect(adapter.requests, 1, reason: 'nine seconds after the last one');

        await tester.pump(const Duration(seconds: 1));
        status.recheckAfterMapMoved();
        await flush(tester);
        expect(adapter.requests, 2, reason: 'ten seconds after the last one');
      });

      testWidgets('no request without a server address', (tester) async {
        final adapter = unreachable();
        final c = unconfigured(adapter);
        final status = c.read(onlineStatusProvider.notifier)..markOffline();

        status.recheckAfterMapMoved();
        await flush(tester);

        expect(adapter.requests, 0);
      });
    });

    group('after the network changed', () {
      for (final online in [false, true]) {
        testWidgets(
          'one request while ${online ? 'online' : 'offline'}, '
          'right after another check',
          (tester) async {
            final adapter = _RecordingAdapter(_StatusAdapter(200));
            final c = container(tester, adapter);
            final status = c.read(onlineStatusProvider.notifier);
            online ? status.markOnline() : status.markOffline();

            status.refresh();
            await flush(tester);
            status.recheckAfterNetworkChange();
            await flush(tester);

            expect(adapter.requests, 2);
          },
        );
      }

      testWidgets('a running check is awaited, then one more runs', (
        tester,
      ) async {
        final adapter = _RecordingAdapter(_StatusAdapter(200))
          ..gate = Completer<void>();
        final status = container(
          tester,
          adapter,
        ).read(onlineStatusProvider.notifier);

        status.refresh();
        await flush(tester);
        for (var i = 0; i < 3; i++) {
          status.recheckAfterNetworkChange();
        }
        await flush(tester);
        expect(adapter.requests, 1, reason: 'waiting for the running check');

        adapter.gate!.complete();
        await flush(tester);
        expect(adapter.requests, 2, reason: 'one more, not one per call');
      });

      testWidgets('no request without a server address', (tester) async {
        final adapter = unreachable();
        final c = unconfigured(adapter);

        c.read(onlineStatusProvider.notifier).recheckAfterNetworkChange();
        await flush(tester);

        expect(adapter.requests, 0);
      });
    });
  });

  group('OnlineStatus api client', () {
    test(
      'updateBaseUrl accepts a bare host — Dio throws on a hostless baseUrl, '
      'which is what left the instance picker refusing to close',
      () {
        final container = ProviderContainer(
          overrides: [
            cookieJarProvider.overrideWithValue(
              PersistCookieJar(storage: _MemoryCookieStorage()),
            ),
          ],
        );
        addTearDown(container.dispose);

        container.read(apiProvider.notifier).updateBaseUrl('wanderer.to');
        expect(
          container.read(apiProvider).options.baseUrl,
          'https://wanderer.to/api/v1',
        );
      },
    );

    test('updateBaseUrl keeps a non-default port', () {
      final container = ProviderContainer(
        overrides: [
          cookieJarProvider.overrideWithValue(
            PersistCookieJar(storage: _MemoryCookieStorage()),
          ),
        ],
      );
      addTearDown(container.dispose);

      container
          .read(apiProvider.notifier)
          .updateBaseUrl('https://example.com:8443');
      expect(
        container.read(apiProvider).options.baseUrl,
        'https://example.com:8443/api/v1',
      );
      expect(container.read(apiProvider.notifier).isConfigured, isTrue);
    });

    test('isConfigured flips once a real server URL is applied', () {
      final container = ProviderContainer(
        overrides: [
          cookieJarProvider.overrideWithValue(
            PersistCookieJar(storage: _MemoryCookieStorage()),
          ),
        ],
      );
      addTearDown(container.dispose);

      final api = container.read(apiProvider.notifier);
      expect(api.isConfigured, isFalse);

      api.updateBaseUrl('https://wanderer.example');
      expect(api.isConfigured, isTrue);
    });
  });
}
