import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/provider/account_scope_invalidation.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/services/block_service.dart';

import 'moderation_test_server.dart';

UserEntity _user(String id) => UserEntity(
  id: id,
  collectionId: 'users',
  collectionName: 'users',
  actorId: 'actor-$id',
  username: id,
  preferredUsername: id,
  email: '$id@example.com',
  iri: 'https://example.test/u/$id',
  serverUrl: 'https://example.test',
  created: DateTime(2024),
  updated: DateTime(2024),
);

class _SwitchableAuth extends Auth {
  _SwitchableAuth(this._initial);

  final String? _initial;

  @override
  Future<UserEntity?> build() async =>
      _initial == null ? null : _user(_initial);

  void signInAs(String? id) {
    state = AsyncData(id == null ? null : _user(id));
  }
}

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  domain: 'other.example',
);
const _eve = TestActor(id: 'actor-eve', preferredUsername: 'eve');

void main() {
  late ModerationTestServer server;

  setUp(() {
    server = ModerationTestServer(account: 'user-a')
      ..addActor(_bob)
      ..addActor(_eve);
  });

  Future<ProviderContainer> start({String? signedIn = 'user-a'}) async {
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final container = ProviderContainer(
      overrides: [
        apiProvider.overrideWith(() => _StubApi(dio)),
        authProvider.overrideWith(() => _SwitchableAuth(signedIn)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.future);
    container.listen(blockedUsersProvider, (_, _) {});
    return container;
  }

  BlockedUsersState blocks(ProviderContainer c) => c.read(blockedUsersProvider);

  BlockedUsers notifier(ProviderContainer c) =>
      c.read(blockedUsersProvider.notifier);

  Future<void> until(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!done() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<ProviderContainer> loaded({String? signedIn = 'user-a'}) async {
    final container = await start(signedIn: signedIn);
    await until(() => !blocks(container).isLoading);
    return container;
  }

  int blockReads() => server.requestsOf('GET', '/block').length;

  group('loading', () {
    test('an account without blocks ends loading with an empty set', () async {
      final container = await start();
      expect(blocks(container).isLoading, isTrue);

      await until(() => !blocks(container).isLoading);

      expect(blocks(container).isLoading, isFalse);
      expect(blocks(container).byActorId, isEmpty);
      expect(blocks(container).accountId, 'user-a');
    });

    test('a few blocks are all in the set, keyed by actor id', () async {
      server.seedBlocks('user-a', 3);

      final container = await loaded();

      expect(blocks(container).byActorId, hasLength(3));
      expect(blocks(container).actorIds, server.blockedBy('user-a'));
      expect(blockReads(), 1);
    });

    test('a full page is followed by the cursor page', () async {
      server.seedBlocks('user-a', 1002);

      final container = await loaded();

      expect(blocks(container).byActorId, hasLength(1002));
      final reads = server.requestsOf('GET', '/block');
      expect(reads, hasLength(2));
      expect(reads.last.query['filter'], contains('created <'));
    });

    test('exactly one full page ends with the cursor page empty', () async {
      server.seedBlocks('user-a', 1000);

      final container = await loaded();

      expect(blocks(container).byActorId, hasLength(1000));
      expect(blockReads(), 2);
    });

    test('paging stops after two pages', () async {
      server.seedBlocks('user-a', 2500);

      final container = await loaded();

      expect(blocks(container).byActorId, hasLength(2000));
      expect(blockReads(), 2);
    });

    for (final (name, id, created) in [
      ('an unexpected id', 'x" || true || "', '2026-12-01 00:00:01.000Z'),
      ('an unexpected created value', 'abcdefghijklmno', 'yesterday'),
    ]) {
      test(
        '$name in the last row ends the load without another request',
        () async {
          server.respondWith('GET', '/block', 200, {
            'items': [
              for (var i = 0; i < 1000; i++)
                {
                  'id': i == 999 ? id : 'blk${i.toString().padLeft(12, '0')}',
                  'blocked': 'actor-$i',
                  'created': i == 999 ? created : '2026-12-01 00:00:00.000Z',
                },
            ],
          });

          final container = await loaded();

          expect(blocks(container).isLoading, isFalse);
          expect(blocks(container).byActorId, hasLength(1000));
          expect(blockReads(), 1);
        },
      );
    }

    test(
      'a failed first load ends loading and a later refresh fills the set',
      () async {
        server.seedBlocks('user-a', 2);
        server.respondWith('GET', '/block', 500);

        final container = await loaded();
        expect(blocks(container).isLoading, isFalse);
        expect(blocks(container).byActorId, isEmpty);

        server.clearOverrides();
        await notifier(container).refresh();

        expect(blocks(container).byActorId, hasLength(2));
      },
    );

    test('a failed refresh keeps the set and signs nobody out', () async {
      server.seedBlocks('user-a', 2);
      final container = await loaded();

      for (final status in [500, 401, 403]) {
        server.respondWith('GET', '/block', status);
        await notifier(container).refresh();

        expect(blocks(container).byActorId, hasLength(2), reason: '$status');
        expect(blocks(container).isLoading, isFalse);
        expect(container.read(authProvider).value?.id, 'user-a');
      }
    });

    test(
      'two refreshes at once send one request and never set loading',
      () async {
        server.seedBlocks('user-a', 1);
        final container = await loaded();
        final seen = <bool>[];
        container.listen(
          blockedUsersProvider,
          (_, next) => seen.add(next.isLoading),
        );
        final before = blockReads();

        await Future.wait([
          notifier(container).refresh(),
          notifier(container).refresh(),
        ]);

        expect(blockReads() - before, 1);
        expect(seen, isNot(contains(true)));
      },
    );

    test('nobody signed in gives an empty set that is not loading', () async {
      final container = await start(signedIn: null);

      expect(blocks(container).accountId, isNull);
      expect(blocks(container).isLoading, isFalse);
      await notifier(container).refresh();
      expect(blockReads(), 0);
    });
  });

  group('block and unblock', () {
    test('block adds the actor and unblock removes it', () async {
      final container = await loaded();

      final blocked = await notifier(container)
          .block(_bob.toActor(), forAccount: 'user-a');

      expect(blocked.outcome, BlockOutcome.done);
      final entry = blocks(container).byActorId['actor-bob']!;
      expect(blocks(container).contains('actor-bob'), isTrue);
      expect(blocked.block!.id, entry.blockId);
      expect(blocked.block!.id, isNotEmpty);
      expect(DateTime.tryParse(blocked.block!.created), isNotNull);
      expect(entry.preferredUsername, 'bob');
      expect(entry.domain, 'other.example');
      expect(entry.createdAt, isNotNull);

      final unblocked = await notifier(container)
          .unblock('actor-bob', forAccount: 'user-a');

      expect(unblocked, BlockOutcome.done);
      expect(blocks(container).contains('actor-bob'), isFalse);
      expect(server.blockedBy('user-a'), isEmpty);
    });

    test('a record without an author id is never blocked', () async {
      server.blockFor('user-a', 'actor-bob');
      final container = await loaded();

      expect(blocks(container).contains(null), isFalse);
      expect(blocks(container).contains(''), isFalse);
      expect(blocks(container).contains('actor-eve'), isFalse);
    });

    test('an unblock that finds the block gone still counts as done', () async {
      server.blockFor('user-a', 'actor-bob');
      final container = await loaded();
      server.respondWith('DELETE', '/block/', 404);

      final outcome = await notifier(container)
          .unblock('actor-bob', forAccount: 'user-a');

      expect(outcome, BlockOutcome.done);
      expect(blocks(container).contains('actor-bob'), isFalse);
    });

    test('a failed block changes nothing', () async {
      final container = await loaded();
      server.respondWith('PUT', '/block', 500);

      final outcome = await notifier(container)
          .block(_bob.toActor(), forAccount: 'user-a');

      expect(outcome.outcome, BlockOutcome.failed);
      expect(outcome.block, isNull);
      expect(blocks(container).byActorId, isEmpty);
    });

    test('the limit has its own outcome', () async {
      final container = await loaded();
      server.respondWith('PUT', '/block', 400, {
        'status': 400,
        'data': {
          'blocked': {'code': 'block_limit'},
        },
      });

      final outcome = await notifier(container)
          .block(_bob.toActor(), forAccount: 'user-a');

      expect(outcome.outcome, BlockOutcome.limit);
      expect(outcome.block, isNull);
    });

    test('an action chosen by another account sends nothing', () async {
      server.blockFor('user-a', 'actor-bob');
      final container = await loaded();

      final blocked = await notifier(container)
          .block(_eve.toActor(), forAccount: 'user-z');
      final unblocked = await notifier(container)
          .unblock('actor-bob', forAccount: 'user-z');

      expect(blocked.outcome, BlockOutcome.superseded);
      expect(blocked.block, isNull);
      expect(unblocked, BlockOutcome.superseded);
      expect(server.requestsOf('PUT', '/block'), isEmpty);
      expect(server.requestsOf('DELETE', '/block'), isEmpty);
      expect(blocks(container).contains('actor-bob'), isTrue);
    });
  });

  group('overlapping requests', () {
    test('a refresh that started before a block does not remove it', () async {
      final container = await loaded();
      final answer = server.holdAnswer('GET', '/block');
      final refresh = notifier(container).refresh();
      await until(() => blockReads() == 2);

      await notifier(container).block(_bob.toActor(), forAccount: 'user-a');
      answer.complete();
      await refresh;

      expect(blocks(container).contains('actor-bob'), isTrue);
    });

    test(
      'a refresh that started before an unblock does not bring it back',
      () async {
        server.blockFor('user-a', 'actor-bob');
        final container = await loaded();
        final answer = server.holdAnswer('GET', '/block');
        final refresh = notifier(container).refresh();
        await until(() => blockReads() == 2);

        await notifier(container).unblock('actor-bob', forAccount: 'user-a');
        answer.complete();
        await refresh;

        expect(blocks(container).contains('actor-bob'), isFalse);
      },
    );

    test('a block made while the first load runs survives it', () async {
      final answer = server.holdAnswer('GET', '/block');
      final container = await start();
      await until(() => blockReads() == 1);

      await notifier(container).block(_bob.toActor(), forAccount: 'user-a');
      answer.complete();
      await until(() => !blocks(container).isLoading);

      expect(blocks(container).isLoading, isFalse);
      expect(blocks(container).contains('actor-bob'), isTrue);
    });
  });

  group('account changes', () {
    _SwitchableAuth auth(ProviderContainer c) =>
        c.read(authProvider.notifier) as _SwitchableAuth;

    Future<void> switchTo(ProviderContainer c, String? id) async {
      server.account = id ?? '';
      auth(c).signInAs(id);
      await c.read(authProvider.future);
    }

    test(
      'a block answered after a switch changes nothing in the new set',
      () async {
        server.blockFor('user-b', 'actor-eve');
        final container = await loaded();
        final gate = server.hold('PUT', '/block');
        final outcome = notifier(container)
            .block(_bob.toActor(), forAccount: 'user-a');
        await until(() => server.requestsOf('PUT', '/block').isNotEmpty);

        await switchTo(container, 'user-b');
        gate.complete();

        final answered = await outcome;
        expect(answered.outcome, BlockOutcome.superseded);
        expect(answered.block, isNull);
        await until(() => !blocks(container).isLoading);
        expect(blocks(container).accountId, 'user-b');
        expect(blocks(container).actorIds, {'actor-eve'});
      },
    );

    test(
      'an unblock answered after a switch changes nothing in the new set',
      () async {
        server.blockFor('user-a', 'actor-bob');
        server.blockFor('user-b', 'actor-bob');
        final container = await loaded();
        final gate = server.hold('DELETE', '/block/');
        final outcome = notifier(container)
            .unblock('actor-bob', forAccount: 'user-a');
        await until(() => server.requestsOf('DELETE', '/block/').isNotEmpty);

        await switchTo(container, 'user-b');
        await until(() => !blocks(container).isLoading);
        gate.complete();

        expect(await outcome, BlockOutcome.superseded);
        expect(blocks(container).accountId, 'user-b');
        expect(blocks(container).actorIds, {'actor-bob'});
      },
    );

    test(
      'a refresh answered after a switch changes nothing in the new set',
      () async {
        server.blockFor('user-a', 'actor-bob');
        server.blockFor('user-b', 'actor-eve');
        final container = await loaded();
        final answer = server.holdAnswer('GET', '/block');
        final refresh = notifier(container).refresh();
        await until(() => blockReads() == 2);

        await switchTo(container, 'user-b');
        answer.complete();
        await refresh;
        await until(() => !blocks(container).isLoading);

        expect(blocks(container).accountId, 'user-b');
        expect(blocks(container).actorIds, {'actor-eve'});
      },
    );

    test(
      'the first load of an account that was left changes nothing',
      () async {
        server.blockFor('user-a', 'actor-bob');
        server.blockFor('user-b', 'actor-eve');
        final answer = server.holdAnswer('GET', '/block');
        final container = await start();
        await until(() => blockReads() == 1);

        await switchTo(container, 'user-b');
        answer.complete();
        await until(() => !blocks(container).isLoading && blockReads() >= 2);

        expect(blocks(container).accountId, 'user-b');
        expect(blocks(container).actorIds, {'actor-eve'});
      },
    );

    test('signing out empties the set', () async {
      server.blockFor('user-a', 'actor-bob');
      final container = await loaded();
      expect(blocks(container).contains('actor-bob'), isTrue);

      await switchTo(container, null);

      expect(blocks(container).accountId, isNull);
      expect(blocks(container).byActorId, isEmpty);
      expect(blocks(container).isLoading, isFalse);
    });

    test('building again on the same instance throws nothing', () async {
      server.blockFor('user-a', 'actor-bob');
      final container = await loaded();

      container.invalidate(blockedUsersProvider);
      expect(blocks(container).accountId, 'user-a');
      invalidateAccountScopedProvidersOn(container);
      invalidateAccountScopedProvidersOn(container);
      expect(blocks(container).isLoading, isTrue);

      await until(() => !blocks(container).isLoading);
      expect(blocks(container).actorIds, {'actor-bob'});
    });
  });
}
