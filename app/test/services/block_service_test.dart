import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/block_service.dart';

import '../provider/moderation/moderation_test_server.dart';

const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  domain: 'other.example',
);

void main() {
  late ModerationTestServer server;
  late BlockService service;

  setUp(() {
    server = ModerationTestServer(account: 'user-a')..addActor(_bob);
    service = BlockService(
      Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
        ..httpClientAdapter = server,
    );
  });

  group('block', () {
    test('returns the block the server created', () async {
      final result = await service.block('actor-bob');

      expect(result.outcome, BlockOutcome.done);
      expect(result.block!.id, isNotEmpty);
      expect(DateTime.tryParse(result.block!.created), isNotNull);
      expect(server.blockedBy('user-a'), {'actor-bob'});
      expect(server.requestsOf('PUT', '/block').single.body, {
        'blocked': 'actor-bob',
      });
    });

    test('names the limit when the account reached it', () async {
      server.respondWith('PUT', '/block', 400, {
        'status': 400,
        'data': {
          'blocked': {'code': 'block_limit'},
        },
      });

      final result = await service.block('actor-bob');

      expect(result.outcome, BlockOutcome.limit);
      expect(result.block, isNull);
    });

    test('a server error is a failure', () async {
      server.respondWith('PUT', '/block', 500);

      final result = await service.block('actor-bob');

      expect(result.outcome, BlockOutcome.failed);
      expect(result.block, isNull);
    });

    test('an answer without a block id is a failure', () async {
      server.respondWith('PUT', '/block', 200, {'blocked': 'actor-bob'});

      final result = await service.block('actor-bob');

      expect(result.outcome, BlockOutcome.failed);
      expect(result.block, isNull);
    });

    test('a request that is given up on is superseded', () async {
      final hold = server.hold('PUT', '/block');
      final token = CancelToken();

      final pending = service.block('actor-bob', cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();
      final result = await pending;
      hold.complete();

      expect(result.outcome, BlockOutcome.superseded);
      expect(result.block, isNull);
    });
  });

  group('unblock', () {
    test('lifts the block', () async {
      final block = (await service.block('actor-bob')).block!;

      final outcome = await service.unblock(block.id);

      expect(outcome, BlockOutcome.done);
      expect(server.blockedBy('user-a'), isEmpty);
    });

    test('a block that is already gone counts as lifted', () async {
      final outcome = await service.unblock('missing');

      expect(outcome, BlockOutcome.done);
    });

    test('a server error is a failure', () async {
      server.respondWith('DELETE', '/block/', 500);

      expect(await service.unblock('abc'), BlockOutcome.failed);
    });

    test('an id with path characters stays inside the block route', () async {
      await service.unblock('../trail/abc');

      final sent = server.requestsOf('DELETE', '/');
      expect(sent.map((r) => r.path), ['/block/..%2Ftrail%2Fabc']);
    });

    test('an empty id sends nothing', () async {
      expect(await service.unblock(''), BlockOutcome.failed);
      expect(server.requestsOf('DELETE', '/block'), isEmpty);
    });

    test('a request that is given up on is superseded', () async {
      final hold = server.hold('DELETE', '/block/');
      final token = CancelToken();

      final pending = service.unblock('abc', cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();
      final outcome = await pending;
      hold.complete();

      expect(outcome, BlockOutcome.superseded);
    });
  });

  group('blockCursorFilter', () {
    test('builds the filter from the last row', () {
      expect(
        blockCursorFilter({
          'id': 'abcde0123456789',
          'created': '2026-12-01 00:00:05.000Z',
        }),
        '(created < "2026-12-01 00:00:05.000Z" || '
        '(created = "2026-12-01 00:00:05.000Z" && id < "abcde0123456789"))',
      );
    });

    test('passes nothing on that has another shape', () {
      expect(blockCursorFilter(null), isNull);
      expect(
        blockCursorFilter({'id': 'x" || 1=1', 'created': '2026-12-01'}),
        isNull,
      );
    });
  });
}
