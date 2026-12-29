import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/profile/profile_counts_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/remote_record_provider.dart';

/// Answers each request with what [handler] returns, or 500 for null.
class _Adapter implements HttpClientAdapter {
  Object? Function(RequestOptions options) handler = (_) => null;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final body = handler(options);
    return ResponseBody.fromString(
      jsonEncode(body ?? {'message': 'failed'}),
      body == null ? 500 : 200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubApi extends Api {
  _StubApi(this._dio);
  final Dio _dio;

  @override
  Dio build() => _dio;
}

Map<String, dynamic> _entry(String id, {bool readable = true}) => {
  'id': id,
  'actor': 'actor-1',
  'type': 'trail',
  'created': '2024-01-01 00:00:00.000Z',
  'expand': {
    if (readable)
      'item': {
        'id': id,
        'name': id,
        'created': '2024-01-01T00:00:00.000Z',
        'updated': '2024-01-01T00:00:00.000Z',
      },
  },
};

void main() {
  late _Adapter adapter;
  late ProviderContainer container;

  setUp(() {
    adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = adapter;
    container = ProviderContainer(
      overrides: [apiProvider.overrideWith(() => _StubApi(dio))],
    );
    addTearDown(container.dispose);
  });

  group('profile feed', () {
    final provider = profileFeedProvider('@hiker');
    late Map<int, List<Map<String, dynamic>>?> pages;

    setUp(() {
      adapter.handler = (options) {
        final page = options.queryParameters['page'] as int;
        final items = pages[page];
        return items == null
            ? null
            : {'items': items, 'page': page, 'totalPages': 2, 'totalItems': 4};
      };
      addTearDown(container.listen(provider, (_, _) {}).close);
    });

    List<String> ids() =>
        container.read(provider).value!.items.map((i) => i.id).toList();

    test('leaves out unreadable entries and keeps the others', () async {
      pages = {
        1: [_entry('a'), _entry('hidden', readable: false), _entry('b')],
      };
      await container.read(provider.future);
      expect(ids(), ['a', 'b']);
    });

    test('shows an entry that moved to the next page only once', () async {
      pages = {
        1: [_entry('a'), _entry('b')],
        2: [_entry('b'), _entry('c')],
      };
      await container.read(provider.future);
      await container.read(provider.notifier).loadNextPage();
      expect(ids(), ['a', 'b', 'c']);
    });

    test('a failed page keeps the entries and can be retried', () async {
      pages = {
        1: [_entry('a')],
        2: null,
      };
      await container.read(provider.future);
      await container.read(provider.notifier).loadNextPage();

      final failed = container.read(provider);
      expect(failed.hasError, isFalse);
      expect(failed.value!.loadMoreFailed, isTrue);
      expect(failed.value!.isLoadingMore, isFalse);
      expect(ids(), ['a']);

      pages[2] = [_entry('b')];
      await container.read(provider.notifier).loadNextPage();
      expect(container.read(provider).value!.loadMoreFailed, isFalse);
      expect(ids(), ['a', 'b']);
    });
  });

  group('profile counts', () {
    test('count the records of a local actor', () async {
      adapter.handler = (options) => {
        'totalItems': options.path == '/trail' ? 1200 : 7,
      };
      final counts = await container.read(
        profileCountsProvider('actor-1').future,
      );
      expect((counts.trailCount, counts.listCount), (1200, 7));
    });

    test('ask the profile routes for a remote actor', () async {
      const handle = '@alice@other.test';
      adapter.handler = (options) => switch (options.path) {
        '/profile/$handle/trails' => {'totalHits': 40, 'hits': []},
        '/profile/$handle/lists' => {'totalHits': 3, 'hits': []},
        _ => null,
      };
      final counts = await container.read(
        profileCountsProvider('actor-1', remoteHandle: handle).future,
      );
      expect((counts.trailCount, counts.listCount), (40, 3));
    });
  });

  test('a remote record resolves to the id stored on this server', () async {
    adapter.handler = (_) => {'id': 'local-id'};
    final id = await container.read(
      remoteRecordIdProvider('list', 'remote-id', '@alice@other.test').future,
    );
    expect(id, 'local-id');
    expect(adapter.requests.single.path, '/list/remote-id');
    expect(
      adapter.requests.single.queryParameters['handle'],
      '@alice@other.test',
    );
  });
}
