import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_list_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';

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

void main() {
  late ModerationTestServer server;

  setUp(() {
    server = ModerationTestServer(account: 'user-a');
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
    container.listen(blockedUsersListProvider, (_, _) {});
    return container;
  }

  BlockedUsersList notifier(ProviderContainer c) =>
      c.read(blockedUsersListProvider.notifier);

  List<BlockedUser> rows(ProviderContainer c) =>
      c.read(blockedUsersListProvider).value?.users ?? const [];

  List<String> names(ProviderContainer c) => [
    for (final row in rows(c)) row.preferredUsername,
  ];

  Future<void> until(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!done() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  /// The first page and then every further page.
  Future<ProviderContainer> loadedAll({String? signedIn = 'user-a'}) async {
    final container = await start(signedIn: signedIn);
    await container.read(blockedUsersListProvider.future);
    while (container.read(blockedUsersListProvider).value?.hasMore == true) {
      await notifier(container).loadNextPage();
    }
    return container;
  }

  Future<ProviderContainer> loadedFirstPage() async {
    final container = await start();
    await container.read(blockedUsersListProvider.future);
    return container;
  }

  /// The reads the list made. The block set reads with a larger page.
  List<LoggedRequest> pageReads() => [
    for (final r in server.requestsOf('GET', '/block'))
      if (r.query['perPage'] == '30') r,
  ];

  Future<ProviderContainer> withBlockSet(ProviderContainer container) async {
    container.listen(blockedUsersProvider, (_, _) {});
    await until(() => !container.read(blockedUsersProvider).isLoading);
    return container;
  }

  group('paging', () {
    for (final count in [0, 1, 30, 31, 65]) {
      test('$count blocks list every person once, newest first', () async {
        server.seedBlocks('user-a', count);

        final container = await loadedAll();

        expect(names(container), [
          for (var i = count - 1; i >= 0; i--) 'seed$i',
        ]);
      });
    }

    test('blocks created at the same time are ordered by id', () async {
      const created = '2026-12-01 10:00:00.000Z';
      for (final name in ['one', 'two', 'three']) {
        server.addActor(TestActor(id: 'actor-$name', preferredUsername: name));
        server.blockFor('user-a', 'actor-$name', created: created);
      }

      final container = await loadedAll();

      expect(names(container), ['three', 'two', 'one']);
    });

    test('a page is requested with the cursor of the last row', () async {
      server.seedBlocks('user-a', 65);

      await loadedAll();

      final reads = pageReads();
      expect(reads, hasLength(3));
      expect(reads.first.query.containsKey('filter'), isFalse);
      expect(reads[1].query['filter'], contains('created <'));
    });

    test('nothing is requested without a signed-in account', () async {
      final container = await start(signedIn: null);

      await container.read(blockedUsersListProvider.future);

      expect(rows(container), isEmpty);
      expect(server.requests, isEmpty);
    });
  });

  group('a block that ends between two pages', () {
    test('the last loaded row leaves no gap and no repeat', () async {
      server.seedBlocks('user-a', 65);
      final container = await withBlockSet(await loadedFirstPage());
      final last = rows(container).last;

      await notifier(container).loadNextPage();
      expect(rows(container), hasLength(60));
      await container
          .read(blockedUsersProvider.notifier)
          .unblock(last.actorId, forAccount: 'user-a');
      await notifier(container).loadNextPage();

      expect(names(container), [
        for (var i = 64; i >= 0; i--)
          if ('seed$i' != last.preferredUsername) 'seed$i',
      ]);
    });

    test('every loaded row removed still leaves the next page right', () async {
      server.seedBlocks('user-a', 65);
      final container = await withBlockSet(await loadedFirstPage());
      final blockSet = container.read(blockedUsersProvider.notifier);

      for (final row in [...rows(container)]) {
        await blockSet.unblock(row.actorId, forAccount: 'user-a');
      }
      expect(rows(container), isEmpty);
      expect(container.read(blockedUsersListProvider).value?.hasMore, isTrue);
      await notifier(container).loadNextPage();

      expect(names(container), [for (var i = 34; i >= 5; i--) 'seed$i']);
    });

    test('a user who left the set stays out of a page still to come', () async {
      server.seedBlocks('user-a', 65);
      final container = await withBlockSet(await loadedFirstPage());
      final blockSet = container.read(blockedUsersProvider.notifier);
      // The server still lists this block: its answer to the removal is 404.
      server.respondWith('DELETE', '/block/', 404);

      final later = server.actors.values.firstWhere(
        (a) => a.preferredUsername == 'seed10',
      );
      await blockSet.unblock(later.id, forAccount: 'user-a');
      await notifier(container).loadNextPage();
      await notifier(container).loadNextPage();

      expect(names(container), isNot(contains('seed10')));
      expect(names(container), hasLength(64));
    });
  });

  group('failures', () {
    test(
      'a failed second page keeps the first and retries to the end',
      () async {
        server.seedBlocks('user-a', 65);
        final container = await loadedFirstPage();
        expect(rows(container), hasLength(30));

        server.respondWith('GET', '/block', 500);
        await notifier(container).loadNextPage();

        final failed = container.read(blockedUsersListProvider);
        expect(failed.hasError, isTrue);
        expect(failed.value?.users, hasLength(30));

        server.clearOverrides();
        await notifier(container).loadNextPage();
        await notifier(container).loadNextPage();

        expect(rows(container), hasLength(65));
        expect(container.read(blockedUsersListProvider).hasError, isFalse);
      },
    );

    test('a failed first page is an error without rows', () async {
      server.respondWith('GET', '/block', 500);
      final container = await start();

      await expectLater(
        container.read(blockedUsersListProvider.future),
        throwsA(isA<DioException>()),
      );

      final state = container.read(blockedUsersListProvider);
      expect(state.hasError, isTrue);
      expect(state.value, isNull);
    });

    test('an answer without items is an error', () async {
      server.respondWith('GET', '/block', 200, {'message': 'odd'});
      final container = await start();

      await expectLater(
        container.read(blockedUsersListProvider.future),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('rows the server sends incomplete', () {
    test('rows without an actor are left out and paging goes on', () async {
      server.addActor(
        const TestActor(
          id: 'actor-sus',
          preferredUsername: 'sus',
          domain: 'gone.example',
          suspended: true,
        ),
      );
      server.blockFor('user-a', 'actor-sus');
      for (var i = 0; i < 4; i++) {
        server.addActor(
          TestActor(id: 'actor-real$i', preferredUsername: 'r$i'),
        );
        server.blockFor('user-a', 'actor-real$i');
      }
      // The newest 30 blocks name actors the server does not expand.
      for (var i = 0; i < 30; i++) {
        server.blockFor('user-a', 'ghost$i');
      }

      final container = await loadedFirstPage();
      expect(rows(container), isEmpty);
      expect(container.read(blockedUsersListProvider).value?.hasMore, isTrue);

      await notifier(container).loadNextPage();

      expect(names(container), ['r3', 'r2', 'r1', 'r0', 'sus']);
      final partial = rows(container).last;
      expect(partial.domain, 'gone.example');
      expect(partial.created, isNotEmpty);
    });
  });

  group('the block set', () {
    test('an unblock elsewhere removes the row', () async {
      server.seedBlocks('user-a', 3);
      final container = await withBlockSet(await loadedAll());
      final gone = rows(container)[1];

      await container
          .read(blockedUsersProvider.notifier)
          .unblock(gone.actorId, forAccount: 'user-a');

      expect(names(container), ['seed2', 'seed0']);
    });

    test('a block made elsewhere loads the list from the start', () async {
      server.seedBlocks('user-a', 3);
      server.addActor(
        const TestActor(id: 'actor-new', preferredUsername: 'new'),
      );
      final container = await withBlockSet(await loadedAll());
      final reads = pageReads().length;

      final outcome = await container
          .read(blockedUsersProvider.notifier)
          .block(
            const TestActor(
              id: 'actor-new',
              preferredUsername: 'new',
            ).toActor(),
            forAccount: 'user-a',
          );
      await until(() => names(container).contains('new'));

      expect(outcome.outcome, BlockOutcome.done);
      expect(names(container), ['new', 'seed2', 'seed1', 'seed0']);
      expect(pageReads().length, greaterThan(reads));
    });

    test('the first load of the set does not touch the list', () async {
      server.seedBlocks('user-a', 3);
      final container = await loadedAll();

      await withBlockSet(container);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(names(container), ['seed2', 'seed1', 'seed0']);
      expect(pageReads(), hasLength(1));
    });
  });

  group('accounts', () {
    test('another account lists its own blocks', () async {
      server.seedBlocks('user-a', 3);
      server.seedBlocks('user-b', 2);
      final container = await loadedAll();
      expect(rows(container), hasLength(3));

      server.account = 'user-b';
      (container.read(authProvider.notifier) as _SwitchableAuth).signInAs(
        'user-b',
      );
      await until(
        () => container.read(blockedUsersListProvider).value?.users.length == 2,
      );

      expect(rows(container), hasLength(2));
      expect(
        rows(container).map((r) => r.actorId),
        isNot(contains(server.blockedBy('user-a').first)),
      );
    });

    test(
      'signing out empties the list and a late page changes nothing',
      () async {
        server.seedBlocks('user-a', 65);
        final container = await loadedFirstPage();
        expect(rows(container), hasLength(30));

        final release = server.hold('GET', '/block');
        final late = notifier(container).loadNextPage();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        (container.read(authProvider.notifier) as _SwitchableAuth).signInAs(
          null,
        );
        await until(() => rows(container).isEmpty);
        release.complete();
        await late;
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(rows(container), isEmpty);
      },
    );
  });
}
