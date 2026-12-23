// What is loaded again when the content refresh signal fires, against the fake
// server. Providers that fetch go through its request log; the two that read
// the device (the own profile and a profile's trails) are replaced by
// providers that count their builds.

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/list/list_search_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/profile/follow_provider.dart';
import 'package:wanderer/provider/profile/profile_constants.dart';
import 'package:wanderer/provider/profile/profile_counts_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/profile/profile_follows_provider.dart';
import 'package:wanderer/provider/profile/profile_lists_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/provider/profile/profile_trails_provider.dart';
import 'package:wanderer/provider/trail/comment_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';
import 'package:wanderer/provider/trail/summit_log_provider.dart';
import 'package:wanderer/provider/trail/trail_search_provider.dart';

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

const _me = TestActor(id: 'actor-me', preferredUsername: 'tester');
const _alice = TestActor(
  id: 'actor-alice',
  preferredUsername: 'alice',
  domain: 'a.example',
);
const _carol = TestActor(
  id: 'actor-carol',
  preferredUsername: 'carol',
  domain: 'c.example',
);
const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  domain: 'b.example',
);

int _ownProfileBuilds = 0;
int _profileTrailsBuilds = 0;

class _CountingOwnProfile extends OwnProfile {
  @override
  Future<Actor> build() async {
    _ownProfileBuilds++;
    return _me.toActor();
  }
}

class _CountingProfileTrails extends ProfileTrailsNotifier {
  @override
  Future<ProfileTrailsState> build(String handle, {String? showBlocked}) async {
    _profileTrailsBuilds++;
    return const ProfileTrailsState(
      trails: [],
      page: 1,
      perPage: kProfileSearchPerPage,
      totalPages: 1,
      offline: false,
      isOwnHandle: false,
    );
  }
}

void main() {
  late ModerationTestServer server;

  setUp(() {
    _ownProfileBuilds = 0;
    _profileTrailsBuilds = 0;
    server = ModerationTestServer()
      ..addActor(_me)
      ..addActor(_alice)
      ..addActor(_carol)
      ..addActor(_bob)
      ..setFollows(_alice.handle, 'followers', ['actor-carol', 'actor-bob'])
      ..setFollows(_carol.handle, 'following', ['actor-alice', 'actor-bob']);
  });

  Future<ProviderContainer> start() async {
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final container = ProviderContainer(
      // A failed fetch is not tried again by itself, so every request in the
      // log is one the refetch provider caused.
      retry: (_, _) => null,
      overrides: [
        apiProvider.overrideWith(() => _StubApi(dio)),
        authProvider.overrideWith(_StubAuth.new),
        ownProfileProvider.overrideWith(_CountingOwnProfile.new),
        profileTrailsProvider(_alice.handle)
            .overrideWith(_CountingProfileTrails.new),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.future);
    container.listen(contentRefetchProvider, (_, _) {});
    return container;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 400));

  /// Puts every provider the refetch provider knows about into use.
  Future<void> useAll(ProviderContainer container) async {
    void use(ProviderListenable<Object?> provider) =>
        container.listen(provider, (_, _) {});

    use(listSearchProvider);
    use(trailSearchProvider);
    use(profileFollowsProvider(_alice.handle, 'followers'));
    use(profileFollowsProvider(_carol.handle, 'following'));
    use(ownProfileProvider);

    use(commentProvider('t1'));
    use(summitLogListProvider('t1'));
    use(listProvider('l1'));
    use(profileProvider(_alice.handle));
    use(profileCountsProvider(_alice.id));
    use(followProvider(_alice.id));
    use(profileFeedProvider(_alice.handle));
    use(profileListsProvider(_alice.handle));
    use(profileTrailsProvider(_alice.handle));
    await settle();
  }

  void reload(ProviderContainer c) =>
      c.read(contentRefreshProvider.notifier).reload();

  int count(String method, bool Function(String path) matches) => server
      .requests
      .where((r) => r.method == method && matches(r.path))
      .length;

  /// How often each provider has fetched or built.
  Map<String, int> loads() => {
    'list search': count('POST', (p) => p == '/search/lists'),
    'trail search': count('POST', (p) => p == '/search/trails'),
    'followers': server.requests
        .where(
          (r) => r.path.endsWith('/follows') && r.query['type'] == 'followers',
        )
        .length,
    'following': server.requests
        .where(
          (r) => r.path.endsWith('/follows') && r.query['type'] == 'following',
        )
        .length,
    'own profile': _ownProfileBuilds,
    'comments': count('GET', (p) => p == '/trail/t1/comment'),
    'summit logs': count('GET', (p) => p == '/summit-log'),
    'list': count('GET', (p) => p == '/list/l1'),
    'profile': count('GET', (p) => p == '/profile/${_alice.handle}'),
    'counts': count('GET', (p) => p == '/trail'),
    'follow': count('GET', (p) => p == '/follow'),
    'feed': count('GET', (p) => p == '/profile/${_alice.handle}/feed'),
    'profile lists': count(
      'POST',
      (p) => p == '/profile/${_alice.handle}/lists',
    ),
    'profile trails': _profileTrailsBuilds,
  };

  Map<String, int> grew(Map<String, int> before, Map<String, int> after) => {
    for (final key in after.keys)
      if (after[key]! > before[key]!) key: after[key]! - before[key]!,
  };

  test(
    'every provider is in use and has loaded before the first signal',
    () async {
      final container = await start();
      await useAll(container);

      for (final entry in loads().entries) {
        expect(entry.value, greaterThan(0), reason: entry.key);
      }
    },
  );

  test('a signal loads every provider in use again, once each', () async {
    final container = await start();
    await useAll(container);
    final before = loads();

    reload(container);
    await settle();

    expect(grew(before, loads()), {for (final key in before.keys) key: 1});
  });

  test(
    'a signal asks the server for no list of the viewer\'s blocks',
    () async {
      final container = await start();
      await useAll(container);

      reload(container);
      await settle();

      expect(count('GET', (p) => p == '/block'), 0);
    },
  );

  test('every signal loads again, also when nothing changed', () async {
    final container = await start();
    await useAll(container);
    reload(container);
    await settle();
    final before = loads();

    reload(container);
    await settle();

    expect(grew(before, loads()), {for (final key in before.keys) key: 1});
  });

  test('a list drops the rows of an author blocked since it loaded', () async {
    server.comments.add(const TestComment('c-bob', 't1', 'actor-bob'));
    server.comments.add(const TestComment('c-carol', 't1', 'actor-carol'));
    final container = await start();
    await useAll(container);
    List<String> ids() => [
      for (final c in container.read(commentProvider('t1')).value ?? const [])
        c.id,
    ];
    expect(ids(), ['c-bob', 'c-carol']);

    server.blockFor('user-me', _bob.id);
    reload(container);
    await settle();

    expect(ids(), ['c-carol']);
  });

  test('a list keeps its rows while the new answer is on its way and when '
      'it fails', () async {
    server.comments.add(const TestComment('c-carol', 't1', 'actor-carol'));
    final container = await start();
    await useAll(container);
    List<String> ids() => [
      for (final c in container.read(commentProvider('t1')).value ?? const [])
        c.id,
    ];

    final answer = server.holdAnswer('GET', '/trail/t1/comment');
    reload(container);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(container.read(commentProvider('t1')).isLoading, isTrue);
    expect(ids(), ['c-carol']);
    answer.complete();
    await settle();

    server.respondWith('GET', '/trail/t1/comment', 500);
    reload(container);
    await settle();
    expect(container.read(commentProvider('t1')).hasError, isTrue);
    expect(ids(), ['c-carol']);
  });

  test('providers that nobody uses are neither built nor loaded', () async {
    final container = await start();
    final trailSearch = container.listen(trailSearchProvider, (_, _) {});
    await settle();
    trailSearch.close();
    await settle();
    final requests = server.requests.length;

    reload(container);
    await settle();
    reload(container);
    await settle();

    expect(server.requests.length, requests);
    expect(_ownProfileBuilds, 0);
    expect(_profileTrailsBuilds, 0);
  });

  test('the first signal counts from zero and every call raises it by one',
      () async {
    final container = await start();

    expect(container.read(contentRefreshProvider), 0);
    reload(container);
    reload(container);

    expect(container.read(contentRefreshProvider), 2);
  });
}
