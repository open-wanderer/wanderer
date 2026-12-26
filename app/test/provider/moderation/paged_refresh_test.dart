// What a paged list holds after the content refresh signal, with the real
// providers against the fake server.

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/list/list_search_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_list_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/profile/profile_follows_provider.dart';
import 'package:wanderer/provider/profile/profile_lists_provider.dart';

import 'moderation_test_server.dart';

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user-me',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor-me',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.test/u/tester',
    serverUrl: 'https://example.test',
    created: DateTime(2024),
    updated: DateTime(2024),
  );
}

const _alice = TestActor(
  id: 'actor-alice',
  preferredUsername: 'alice',
  domain: 'a.example',
);

/// One paged list: how to hold it in use, load its next page and read what it
/// holds.
class _Paged {
  final void Function(ProviderContainer) use;
  final Future<void> Function(ProviderContainer) loadNextPage;
  final List<String> Function(ProviderContainer) rows;
  final String method;
  final String path;

  const _Paged({
    required this.use,
    required this.loadNextPage,
    required this.rows,
    required this.method,
    required this.path,
  });
}

final _handle = _alice.handle;

final _cases = <String, _Paged>{
  'the list search': _Paged(
    use: (c) => c.listen(listSearchProvider, (_, _) {}),
    loadNextPage: (c) => c.read(listSearchProvider.notifier).loadNextPage(),
    rows: (c) => [
      for (final l in c.read(listSearchProvider).value?.lists ?? const []) l.id,
    ],
    method: 'POST',
    path: '/search/lists',
  ),
  'the lists of a profile': _Paged(
    use: (c) => c.listen(profileListsProvider(_handle), (_, _) {}),
    loadNextPage: (c) =>
        c.read(profileListsProvider(_handle).notifier).loadNextPage(),
    rows: (c) => [
      for (final l
          in c.read(profileListsProvider(_handle)).value?.lists ?? const [])
        l.id,
    ],
    method: 'POST',
    path: '/profile/$_handle/lists',
  ),
  'the feed of a profile': _Paged(
    use: (c) => c.listen(profileFeedProvider(_handle), (_, _) {}),
    loadNextPage: (c) =>
        c.read(profileFeedProvider(_handle).notifier).loadNextPage(),
    rows: (c) => [
      for (final i
          in c.read(profileFeedProvider(_handle)).value?.items ?? const [])
        i.id,
    ],
    method: 'GET',
    path: '/profile/$_handle/feed',
  ),
  'the followers of a profile': _Paged(
    use: (c) =>
        c.listen(profileFollowsProvider(_handle, 'followers'), (_, _) {}),
    loadNextPage: (c) => c
        .read(profileFollowsProvider(_handle, 'followers').notifier)
        .loadNextPage(),
    rows: (c) => [
      for (final a
          in c
                  .read(profileFollowsProvider(_handle, 'followers'))
                  .value
                  ?.items ??
              const [])
        a.id,
    ],
    method: 'GET',
    path: '/profile/$_handle/follows',
  ),
};

void main() {
  late ModerationTestServer server;

  setUp(() {
    server = ModerationTestServer()
      ..addActor(_alice)
      ..listPageSize = 2
      ..profilePageSize = 2
      ..followsPageSize = 2
      ..lists.addAll([
        for (var i = 1; i <= 7; i++) TestList('list-$i', _alice.id),
      ]);
    final followers = [
      for (var i = 1; i <= 7; i++)
        TestActor(id: 'follower-$i', preferredUsername: 'follower$i'),
    ];
    followers.forEach(server.addActor);
    server.setFollows(_alice.handle, 'followers', [
      for (final f in followers) f.id,
    ]);
  });

  Future<ProviderContainer> start({
    Duration? Function(int, Object)? retry,
  }) async {
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final container = ProviderContainer(
      retry: retry ?? (_, _) => null,
      overrides: [
        apiProvider.overrideWith(() => _StubApi(dio)),
        authProvider.overrideWith(_StubAuth.new),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.future);
    container.listen(contentRefetchProvider, (_, _) {});
    return container;
  }

  Future<void> settle([int milliseconds = 300]) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  void signal(ProviderContainer c) =>
      c.read(contentRefreshProvider.notifier).reload();

  for (final MapEntry(key: name, value: paged) in _cases.entries) {
    group(name, () {
      int requests() => server.requests
          .where((r) => r.method == paged.method && r.path == paged.path)
          .length;

      Future<ProviderContainer> loadTwoPages({
        Duration? Function(int, Object)? retry,
      }) async {
        final container = await start(retry: retry);
        paged.use(container);
        await settle();
        await paged.loadNextPage(container);
        expect(paged.rows(container), hasLength(4));
        return container;
      }

      test('keeps the loaded pages through a refresh, in one step', () async {
        final container = await loadTwoPages();
        final before = requests();
        final lengths = <int>{};
        container.listen(contentRefreshProvider, (_, _) {});
        final rows = paged.rows(container);

        signal(container);
        for (var i = 0; i < 30; i++) {
          await settle(10);
          lengths.add(paged.rows(container).length);
        }

        expect(paged.rows(container), rows);
        expect(lengths, {4});
        expect(requests(), before + 2);
      });

      test('goes on with the page after the loaded ones', () async {
        final container = await loadTwoPages();
        signal(container);
        await settle();

        await paged.loadNextPage(container);

        expect(paged.rows(container), hasLength(6));
        expect(paged.rows(container).toSet(), hasLength(6));
      });

      test(
        'keeps the loaded pages when a retry of the reload succeeds',
        () async {
          final container = await loadTwoPages(
            retry: (count, _) =>
                count >= 2 ? null : const Duration(milliseconds: 200),
          );
          server.respondWith(paged.method, paged.path, 500);

          signal(container);
          await settle(100);
          expect(paged.rows(container), hasLength(4));
          server.clearOverrides();
          await settle(500);

          expect(paged.rows(container), hasLength(4));
        },
      );

      test(
        'starts at page 1 when it is loaded again for another reason',
        () async {
          final container = await loadTwoPages();
          signal(container);
          await settle();

          switch (name) {
            case 'the list search':
              container.invalidate(listSearchProvider);
            case 'the lists of a profile':
              container.invalidate(profileListsProvider(_handle));
            case 'the feed of a profile':
              container.invalidate(profileFeedProvider(_handle));
            default:
              container.invalidate(
                profileFollowsProvider(_handle, 'followers'),
              );
          }
          await settle();

          expect(paged.rows(container), hasLength(2));
        },
      );
    });
  }

  group('the blocked users', () {
    setUp(() => server.seedBlocks('user-me', 65));

    int rows(ProviderContainer c) =>
        c.read(blockedUsersListProvider).value?.users.length ?? 0;

    Future<ProviderContainer> loadTwoPages() async {
      final container = await start();
      container.listen(blockedUsersListProvider, (_, _) {});
      await settle();
      await container.read(blockedUsersListProvider.notifier).loadNextPage();
      expect(rows(container), 60);
      return container;
    }

    test('keeps the loaded pages through a refresh', () async {
      final container = await loadTwoPages();

      signal(container);
      await settle();

      expect(rows(container), 60);
    });

    test('starts at page 1 on a reload after a change of its own', () async {
      final container = await loadTwoPages();
      await container
          .read(blockedUsersListProvider.notifier)
          .ownChange(() async => signal(container));

      container.invalidate(blockedUsersListProvider);
      await settle();

      expect(rows(container), 30);
    });
  });
}
