import 'dart:async';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';

class _MemoryCookieStorage implements Storage {
  final _data = <String, String>{};

  @override
  Future<void> init(bool persistSession, bool ignoreExpires) async {}

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async => _data[key] = value;

  @override
  Future<void> delete(String key) async => _data.remove(key);

  @override
  Future<void> deleteAll(List<String> keys) async => keys.forEach(_data.remove);
}

/// Holds every request until the test answers it. The answer is delivered even
/// when the request was cancelled meanwhile, as a response that was already on
/// its way would be.
class _HeldServer implements HttpClientAdapter {
  final pending = <String, Completer<ResponseBody>>{};

  /// Completes once the client has handed the request for [path] to the adapter.
  Future<void> arrived(String path) async {
    for (var i = 0; i < 500 && !pending.containsKey(path); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 4));
    }
    if (!pending.containsKey(path)) fail('$path never reached the adapter');
  }

  void answer(String path, {String? setCookie}) {
    pending[path]!.complete(
      ResponseBody.fromString(
        '{}',
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
          if (setCookie != null) 'set-cookie': [setCookie],
        },
      ),
    );
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final completer = Completer<ResponseBody>();
    pending[options.path] = completer;
    return completer.future;
  }

  @override
  void close({bool force = false}) {}
}

Matcher get _cancelled => throwsA(
  isA<DioException>().having((e) => e.type, 'type', DioExceptionType.cancel),
);

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  late ProviderContainer container;
  late PersistCookieJar jar;
  late _HeldServer server;
  late Dio dio;
  late Api api;

  setUp(() {
    jar = PersistCookieJar(storage: _MemoryCookieStorage());
    container = ProviderContainer(
      overrides: [cookieJarProvider.overrideWithValue(jar)],
    );
    addTearDown(container.dispose);
    api = container.read(apiProvider.notifier);
    api.updateBaseUrl('https://server.example');
    server = _HeldServer();
    dio = container.read(apiProvider)..httpClientAdapter = server;
  });

  Future<Response<dynamic>> request(String path, [CancelToken? token]) =>
      dio.get<dynamic>(path, cancelToken: token);

  Future<List<Cookie>> storedCookies() =>
      jar.loadForRequest(Uri.parse('https://server.example/api/v1/'));

  test('cancelling the returned token ends only its request', () async {
    final own = api.sessionBoundCancelToken();
    final other = api.sessionBoundCancelToken();
    final ended = request('/own', own);
    final kept = request('/other', other);
    final plain = request('/plain');
    final endedOutcome = expectLater(ended, _cancelled);
    await Future.wait([
      server.arrived('/own'),
      server.arrived('/other'),
      server.arrived('/plain'),
    ]);

    own.cancel('left the form');
    await endedOutcome;
    server.answer('/other');
    server.answer('/plain');

    expect((await kept).statusCode, 200);
    expect((await plain).statusCode, 200);
    expect(other.isCancelled, isFalse);
  });

  test('cancelPendingRequests ends it as well', () async {
    final token = api.sessionBoundCancelToken();
    final ended = request('/report', token);
    final outcome = expectLater(ended, _cancelled);
    await server.arrived('/report');

    api.cancelPendingRequests();

    await outcome;
    expect(token.isCancelled, isTrue);
  });

  test('cancelPendingRequests ends every token handed out', () async {
    final tokens = [for (var i = 0; i < 50; i++) api.sessionBoundCancelToken()];
    tokens.first.cancel('left the form');

    api.cancelPendingRequests();
    await _settle();

    expect(tokens.every((t) => t.isCancelled), isTrue);
  });

  test(
    'the answer to a request ended by a sign-out stores no cookie',
    () async {
      final token = api.sessionBoundCancelToken();
      final ended = request('/report', token);
      final outcome = expectLater(ended, _cancelled);
      await server.arrived('/report');

      api.cancelPendingRequests();
      server.answer('/report', setCookie: 'pb_auth=old-session; Path=/');

      await outcome;
      await _settle();
      expect(await storedCookies(), isEmpty);
    },
  );

  test('a request with a token of its own survives a sign-out', () async {
    final own = CancelToken();
    final download = request('/download', own);
    await server.arrived('/download');

    api.cancelPendingRequests();
    server.answer('/download');

    expect((await download).statusCode, 200);
    expect(own.isCancelled, isFalse);
  });

  test('a token taken after the sign-out is alive', () async {
    api.cancelPendingRequests();
    final token = api.sessionBoundCancelToken();
    await _settle();

    final pending = request('/report', token);
    await server.arrived('/report');
    server.answer('/report', setCookie: 'pb_auth=new-session; Path=/');

    expect(token.isCancelled, isFalse);
    expect((await pending).statusCode, 200);
    expect(await storedCookies(), isNotEmpty);
  });

  test('a token taken after the sign-out ends with the next one', () async {
    api.cancelPendingRequests();
    final token = api.sessionBoundCancelToken();
    await _settle();

    api.cancelPendingRequests();
    await _settle();

    expect(token.isCancelled, isTrue);
  });

  test(
    'a token taken in the same turn as the sign-out belongs to the new session',
    () async {
      final before = api.sessionBoundCancelToken();
      api.cancelPendingRequests();
      final after = api.sessionBoundCancelToken();
      await _settle();

      expect(before.isCancelled, isTrue);
      expect(after.isCancelled, isFalse);
    },
  );

  test(
    'a token cancelled early is not touched again by the sign-out',
    () async {
      final token = api.sessionBoundCancelToken()..cancel('left the form');

      expect(api.cancelPendingRequests, returnsNormally);
      await _settle();

      expect(token.cancelError?.error, 'left the form');
    },
  );
}
