import 'dart:convert';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/cookie_jar_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/trail/trail_polyline_provider.dart';

/// Decodes at precision 5 to (38.5, -120.2), (40.7, -120.95), (43.252, -126.453).
const _valid = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';

/// The first 11 characters of [_valid]: the string ends inside a value, which
/// makes the decoder throw.
const _malformed = '_p~iF~ps|U_';

const _fetched = '??_ibE_ibE';

class _TrailAdapter implements HttpClientAdapter {
  _TrailAdapter(this.polyline);

  String? polyline;
  final requests = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri.path);
    return ResponseBody.fromString(
      jsonEncode({
        'id': 'trail-1',
        'name': 'Trail',
        'created': '2026-01-01T00:00:00Z',
        'updated': '2026-01-01T00:00:00Z',
        'polyline': ?polyline,
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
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

({ProviderContainer container, _TrailAdapter adapter}) _open({
  String? stored,
  String? served,
  bool online = true,
  bool withStoredOverride = true,
}) {
  final adapter = _TrailAdapter(served);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      cookieJarProvider.overrideWithValue(
        PersistCookieJar(storage: _MemoryCookieStorage()),
      ),
      authProvider.overrideWith(_StubAuth.new),
      if (withStoredOverride)
        storedTrailPolylineProvider.overrideWith((ref, id) => stored),
    ],
  );
  addTearDown(container.dispose);
  container.read(apiProvider.notifier).updateBaseUrl('https://server.example');
  container.read(apiProvider).httpClientAdapter = adapter;
  if (!online) container.read(onlineStatusProvider.notifier).markOffline();
  return (container: container, adapter: adapter);
}

void main() {
  group('trailPolyline', () {
    test('a stored line is used online without a request', () async {
      final t = _open(stored: _valid, served: _fetched);

      final points = await t.container.read(trailPolylineProvider('t').future);

      expect(points, hasLength(3));
      expect(points!.first.lat, closeTo(38.5, 1e-9));
      expect(points.first.lon, closeTo(-120.2, 1e-9));
      expect(t.adapter.requests, isEmpty);
    });

    test('a stored line is used offline without a request', () async {
      final t = _open(stored: _valid, served: _fetched, online: false);

      final points = await t.container.read(trailPolylineProvider('t').future);

      expect(points, hasLength(3));
      expect(t.adapter.requests, isEmpty);
    });

    test('online without a stored line asks the server once', () async {
      final t = _open(served: _valid);

      final points = await t.container.read(trailPolylineProvider('t').future);

      expect(points, hasLength(3));
      expect(t.adapter.requests, ['/api/v1/trail/t']);
    });

    test('an empty stored line counts as none', () async {
      final t = _open(stored: '', served: _valid);

      final points = await t.container.read(trailPolylineProvider('t').future);

      expect(points, hasLength(3));
      expect(t.adapter.requests, hasLength(1));
    });

    test('offline without a stored line is null, silently', () async {
      final t = _open(served: _valid, online: false);

      final result = t.container.read(trailPolylineProvider('t').future);

      await expectLater(result, completion(isNull));
      expect(t.adapter.requests, isEmpty);
    });

    test(
      'a malformed stored line falls through to the server online',
      () async {
        final t = _open(stored: _malformed, served: _valid);

        final points = await t.container.read(
          trailPolylineProvider('t').future,
        );

        expect(points, hasLength(3));
        expect(t.adapter.requests, hasLength(1));
      },
    );

    test('a malformed stored line offline is null, silently', () async {
      final t = _open(stored: _malformed, served: _valid, online: false);

      final result = t.container.read(trailPolylineProvider('t').future);

      await expectLater(result, completion(isNull));
      expect(t.adapter.requests, isEmpty);
    });

    test('a malformed line from the server is null, silently', () async {
      final t = _open(served: _malformed);

      final result = t.container.read(trailPolylineProvider('t').future);

      await expectLater(result, completion(isNull));
      expect(t.adapter.requests, hasLength(1));
    });

    test('a server answer without a line is null', () async {
      final t = _open();

      final result = t.container.read(trailPolylineProvider('t').future);

      await expectLater(result, completion(isNull));
      expect(t.adapter.requests, hasLength(1));
    });

    test('without a store the stored line reads as none', () async {
      final t = _open(served: _valid, withStoredOverride: false);

      final points = await t.container.read(trailPolylineProvider('t').future);

      expect(points, hasLength(3));
      expect(t.adapter.requests, hasLength(1));
    });

    test('without a store offline the line is null, silently', () async {
      final t = _open(served: _valid, online: false, withStoredOverride: false);

      final result = t.container.read(trailPolylineProvider('t').future);

      await expectLater(result, completion(isNull));
      expect(t.adapter.requests, isEmpty);
    });
  });
}
