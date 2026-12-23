// Both map providers against the fake moderation server, with a block set the
// test can change at will. The server answers a search from its own state at
// the moment the request arrives, so an answer can be held back and delivered
// after a later one.

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/models/blocked_user.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/block_set_change.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/trail/map_cluster_search_provider.dart';
import 'package:wanderer/provider/trail/map_trail_search_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';

import '../moderation/moderation_test_server.dart';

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

/// One of the two map providers, seen from the outside.
class _Probe {
  const _Probe({
    required this.name,
    required this.path,
    required this.search,
    required this.ids,
    required this.value,
    required this.hasError,
    required this.invalidate,
  });

  final String name;

  /// The path the provider's search posts to.
  final String path;
  final void Function(
    ProviderContainer container,
    LngLatBounds bounds, {
    String? authorId,
    String filterId,
  })
  search;
  final List<String> Function(ProviderContainer container) ids;
  final Object? Function(ProviderContainer container) value;
  final bool Function(ProviderContainer container) hasError;
  final void Function(ProviderContainer container) invalidate;
}

final _trailProbe = _Probe(
  name: 'trail list',
  path: '/search/trails',
  search: (container, bounds, {authorId, filterId = 'map'}) => container
      .read(
        mapTrailSearchProvider(authorId: authorId, filterId: filterId).notifier,
      )
      .searchInBounds(bounds),
  ids: (container) => [
    for (final t
        in container
                .read(mapTrailSearchProvider(authorId: null, filterId: 'map'))
                .value ??
            const [])
      t.id,
  ],
  value: (container) => container
      .read(mapTrailSearchProvider(authorId: null, filterId: 'map'))
      .value,
  hasError: (container) => container
      .read(mapTrailSearchProvider(authorId: null, filterId: 'map'))
      .hasError,
  invalidate: (container) => container.invalidate(
    mapTrailSearchProvider(authorId: null, filterId: 'map'),
  ),
);

final _clusterProbe = _Probe(
  name: 'clusters',
  path: '/search/trails/cluster',
  search: (container, bounds, {authorId, filterId = 'map'}) => container
      .read(
        mapClusterSearchProvider(
          authorId: authorId,
          filterId: filterId,
        ).notifier,
      )
      .searchInBounds(bounds, 12),
  ids: (container) => [
    for (final f
        in (container
                    .read(
                      mapClusterSearchProvider(authorId: null, filterId: 'map'),
                    )
                    .value?['features']
                as List?) ??
            const [])
      ((f as Map)['properties'] as Map)['id'] as String,
  ],
  value: (container) => container
      .read(mapClusterSearchProvider(authorId: null, filterId: 'map'))
      .value,
  hasError: (container) => container
      .read(mapClusterSearchProvider(authorId: null, filterId: 'map'))
      .hasError,
  invalidate: (container) => container.invalidate(
    mapClusterSearchProvider(authorId: null, filterId: 'map'),
  ),
);

final _bounds = LngLatBounds(
  longitudeWest: 10.0,
  latitudeSouth: 46.0,
  longitudeEast: 12.0,
  latitudeNorth: 48.0,
);

final _otherBounds = LngLatBounds(
  longitudeWest: 20.0,
  latitudeSouth: 10.0,
  longitudeEast: 22.0,
  latitudeNorth: 12.0,
);

void main() {
  late ModerationTestServer server;

  setUp(() {
    server = ModerationTestServer()
      ..trails.addAll(const [
        TestTrail('trail_of_bob', 'actor-bob'),
        TestTrail('trail_of_eve', 'actor-eve'),
      ]);
  });

  /// A container whose providers are all listened to, as the map screens do.
  Future<ProviderContainer> start() async {
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final container = ProviderContainer(
      overrides: [
        apiProvider.overrideWith(() => _StubApi(dio)),
        authProvider.overrideWith(_StubAuth.new),
        blockedUsersProvider.overrideWith(SettableBlockedUsers.new),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authProvider.future);
    await container.read(trailFilterProvider('map').future);
    container.listen(blockedUsersProvider, (_, _) {});
    container.listen(
      mapTrailSearchProvider(authorId: null, filterId: 'map'),
      (_, _) {},
    );
    container.listen(
      mapClusterSearchProvider(authorId: null, filterId: 'map'),
      (_, _) {},
    );
    await container.read(
      mapTrailSearchProvider(authorId: null, filterId: 'map').future,
    );
    await container.read(
      mapClusterSearchProvider(authorId: null, filterId: 'map').future,
    );
    return container;
  }

  SettableBlockedUsers blocks(ProviderContainer c) =>
      c.read(blockedUsersProvider.notifier) as SettableBlockedUsers;

  Future<void> until(bool Function() done, {int millis = 10000}) async {
    final deadline = DateTime.now().add(Duration(milliseconds: millis));
    while (!done() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  int searches(_Probe probe) => server.requestsOf('POST', probe.path).length;

  /// The providers of one family wait 400 ms before searching.
  Future<void> searchAndWait(
    ProviderContainer container,
    _Probe probe, {
    LngLatBounds? bounds,
  }) async {
    final before = searches(probe);
    probe.search(container, bounds ?? _bounds);
    await until(() => searches(probe) > before);
    await until(() => probe.ids(container).isNotEmpty);
  }

  /// Lets everything that is still on its way arrive.
  Future<void> quiet() =>
      Future<void>.delayed(const Duration(milliseconds: 700));

  for (final probe in [_trailProbe, _clusterProbe]) {
    group(probe.name, () {
      test(
        'a block asks for the last bounds once, without the debounce',
        () async {
          final container = await start();
          await searchAndWait(container, probe);
          expect(probe.ids(container), ['trail_of_bob', 'trail_of_eve']);
          final before = searches(probe);

          server.blockFor('user-me', 'actor-bob');
          blocks(container).set({'actor-bob'});
          await until(() => searches(probe) > before, millis: 300);

          expect(searches(probe), before + 1);
          await quiet();
          expect(searches(probe), before + 1);
          expect(probe.ids(container), ['trail_of_eve']);
        },
      );

      test('a content refresh asks for the last bounds once, without the '
          'debounce', () async {
        final container = await start();
        await searchAndWait(container, probe);
        final before = searches(probe);

        server.blockFor('user-me', 'actor-bob');
        container.read(contentRefreshProvider.notifier).reload();
        await until(() => searches(probe) > before, millis: 300);

        expect(searches(probe), before + 1);
        await quiet();
        expect(searches(probe), before + 1);
        expect(probe.ids(container), ['trail_of_eve']);
      });

      test('a content refresh sends nothing when no search ran before',
          () async {
        final container = await start();

        container.read(contentRefreshProvider.notifier).reload();
        await quiet();

        expect(searches(probe), 0);
      });

      test('a block sends nothing when no search ran before', () async {
        final container = await start();

        server.blockFor('user-me', 'actor-bob');
        blocks(container).set({'actor-bob'});
        await quiet();

        expect(searches(probe), 0);
      });

      test('a search waiting for its debounce is sent once', () async {
        final container = await start();
        final before = searches(probe);

        probe.search(container, _bounds);
        server.blockFor('user-me', 'actor-bob');
        blocks(container).set({'actor-bob'});
        await until(() => searches(probe) > before);
        await quiet();

        expect(searches(probe), before + 1);
        expect(probe.ids(container), ['trail_of_eve']);
      });

      test(
        'an answer that arrives after a newer one changes nothing',
        () async {
          final container = await start();
          server.trails.add(const TestTrail('trail_gone', 'actor-eve'));
          final older = server.holdAnswer('POST', probe.path);
          final before = searches(probe);
          probe.search(container, _bounds);
          await until(() => searches(probe) > before);

          server.trails.removeWhere((t) => t.id == 'trail_gone');
          server.blockFor('user-me', 'actor-bob');
          final newer = server.holdAnswer('POST', probe.path);
          blocks(container).set({'actor-bob'});
          await until(() => searches(probe) > before + 1);

          newer.complete();
          await until(() => probe.ids(container).isNotEmpty);
          expect(probe.ids(container), ['trail_of_eve']);
          older.complete();
          await quiet();

          expect(probe.ids(container), ['trail_of_eve']);
        },
      );

      test('an answer from before a rebuild is dropped', () async {
        final container = await start();
        final older = server.holdAnswer('POST', probe.path);
        final before = searches(probe);
        probe.search(container, _bounds);
        await until(() => searches(probe) > before);

        probe.invalidate(container);
        await Future<void>.delayed(Duration.zero);
        older.complete();
        await quiet();

        expect(probe.ids(container), isEmpty);
      });

      test('a failed new request keeps what was shown', () async {
        final container = await start();
        await searchAndWait(container, probe);
        final before = searches(probe);

        server.respondWith('POST', probe.path, 500);
        blocks(container).set({'actor-nobody'});
        await until(() => searches(probe) > before);
        await until(() => probe.hasError(container));

        expect(probe.hasError(container), isTrue);
        expect(probe.value(container), isNotNull);
        expect(probe.ids(container), ['trail_of_bob', 'trail_of_eve']);
      });

      test('an unblock asks once and the trails are back', () async {
        final container = await start();
        server.blockFor('user-me', 'actor-bob');
        blocks(container).set({'actor-bob'});
        await searchAndWait(container, probe);
        expect(probe.ids(container), ['trail_of_eve']);
        final before = searches(probe);

        server.unblockFor('user-me', 'actor-bob');
        blocks(container).set({});
        await until(() => searches(probe) > before, millis: 300);
        await until(() => probe.ids(container).length == 2);
        await quiet();

        expect(searches(probe), before + 1);
        expect(probe.ids(container), ['trail_of_bob', 'trail_of_eve']);
      });

      test('the end of the first load sends nothing', () async {
        final container = await start();
        await searchAndWait(container, probe);
        final before = searches(probe);

        blocks(container).set({}, isLoading: true);
        blocks(container).set({'actor-bob'});
        await quiet();

        expect(searches(probe), before);
      });

      test('a refresh without a difference sends nothing', () async {
        final container = await start();
        server.blockFor('user-me', 'actor-bob');
        blocks(container).set({'actor-bob'});
        await searchAndWait(container, probe);
        await quiet();
        final before = searches(probe);

        blocks(container).set({'actor-bob'});
        await quiet();

        expect(searches(probe), before);
      });

      test('an account switch sends nothing', () async {
        final container = await start();
        await searchAndWait(container, probe);
        final before = searches(probe);

        blocks(container).set({'actor-bob'}, accountId: 'user-other');
        await quiet();

        expect(searches(probe), before);
      });
    });
  }

  for (final probe in [_trailProbe, _clusterProbe]) {
    test('${probe.name}: the maps of two families search their own bounds '
        'again', () async {
      final container = await start();
      container.listen(
        mapTrailSearchProvider(authorId: 'actor-eve', filterId: 'profile'),
        (_, _) {},
      );
      container.listen(
        mapClusterSearchProvider(authorId: 'actor-eve', filterId: 'profile'),
        (_, _) {},
      );
      await container.read(trailFilterProvider('profile').future);
      await searchAndWait(container, probe);
      final before = searches(probe);
      probe.search(
        container,
        _otherBounds,
        authorId: 'actor-eve',
        filterId: 'profile',
      );
      await until(() => searches(probe) > before);
      await quiet();
      final both = server.requestsOf('POST', probe.path);

      server.blockFor('user-me', 'actor-bob');
      blocks(container).set({'actor-bob'});
      await quiet();

      final again = server
          .requestsOf('POST', probe.path)
          .skip(both.length)
          .map((r) => r.body.toString())
          .toList();
      expect(again, hasLength(2));
      expect(
        again.where((b) => b.contains('46.0') && !b.contains('22.0')),
        hasLength(1),
      );
      expect(
        again.where((b) => b.contains('22.0') && b.contains('actor-eve')),
        hasLength(1),
      );
    });
  }

  group('blockSetChange', () {
    BlockedUsersState state(
      Set<String> ids, {
      String? account = 'user-me',
      bool loading = false,
    }) => BlockedUsersState(
      accountId: account,
      isLoading: loading,
      byActorId: {
        for (final id in ids) id: BlockedUser(blockId: 'b$id', actorId: id),
      },
    );

    test('reports who was added and who was removed', () {
      final change = blockSetChange(state({'a', 'b'}), state({'b', 'c'}))!;

      expect(change.added, {'c'});
      expect(change.removed, {'a'});
    });

    test('is null without a previous state or a difference', () {
      expect(blockSetChange(null, state({'a'})), isNull);
      expect(blockSetChange(state({'a'}), state({'a'})), isNull);
    });

    test('is null for an account change and for the end of the first load', () {
      expect(
        blockSetChange(state({'a'}), state({'b'}, account: 'user-other')),
        isNull,
      );
      expect(blockSetChange(state({}, loading: true), state({'a'})), isNull);
      expect(
        blockSetChange(state({}, loading: true), state({'a'}, loading: true)),
        isNotNull,
      );
    });
  });
}
