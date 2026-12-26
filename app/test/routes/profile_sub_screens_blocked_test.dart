// The trails and lists screens of a profile with the real paged providers and a
// fake server. Only the signed-in user, the
// store and the quick filter are replaced.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:objectbox/objectbox.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/profile/profile_constants.dart';
import 'package:wanderer/provider/profile/profile_trails_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/routes/profile_list_screen.dart';
import 'package:wanderer/routes/profile_trail_screen.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';
import 'package:wanderer/util/trail/offline_filter_bounds.dart';

import '../provider/moderation/moderation_test_server.dart';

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

class _StubApi extends Api {
  _StubApi(this._dio);

  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _StubTrailSync extends TrailSync {
  @override
  Set<String> build() => {};
}

class _StubFilter extends TrailFilterNotifier {
  @override
  Future<TrailFilter> build(String filterId) async =>
      buildDefaultTrailFilter(kOfflineTrailFilterValues);
}

class _FakeBox<T> extends Fake implements Box<T> {
  @override
  List<T> getAll() => [];
}

class _FakeStore extends Fake implements Store {
  @override
  Box<T> box<T>() => _FakeBox<T>();
}

class _StubOwnTrails extends ProfileTrailsNotifier {
  _StubOwnTrails(this._state);

  final ProfileTrailsState _state;

  @override
  Future<ProfileTrailsState> build(
    String handle, {
    String? showBlocked,
  }) async => _state;
}

const _me = TestActor(id: 'actor-me', preferredUsername: 'tester');
const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  domain: 'other.example',
);
const _bobHandle = '@bob@other.example';
const _trailsPath = '/profile/$_bobHandle/trails';
const _listsPath = '/profile/$_bobHandle/lists';

/// Pumps for a while instead of waiting for the frames to stop: a list with
/// another page shows a spinner row that never stops animating.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late ModerationTestServer server;

  setUp(() {
    server = ModerationTestServer()
      ..addActor(_me)
      ..addActor(_bob)
      ..trails.addAll([
        for (var i = 1; i <= 8; i++)
          TestTrail('trail_${i}_of_bob', 'actor-bob'),
      ])
      ..lists.addAll([
        for (var i = 1; i <= 8; i++) TestList('list_${i}_of_bob', 'actor-bob'),
      ]);
  });

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    required String location,
    String? revealed,
    Size size = const Size(800, 3000),
    List<dynamic> overrides = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final router = GoRouter(
      initialLocation: location,
      initialExtra: revealed,
      routes: [
        GoRoute(
          path: '/profile/:handle/trails',
          builder: (context, state) => ProfileTrailScreen(
            handle: state.pathParameters['handle']!,
            revealedActorId: revealedActorIdOf(state.extra),
          ),
        ),
        GoRoute(
          path: '/profile/:handle/lists',
          builder: (context, state) => ProfileListScreen(
            handle: state.pathParameters['handle']!,
            revealedActorId: revealedActorIdOf(state.extra),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_StubAuth.new),
          objectBoxProvider.overrideWithValue(_FakeStore()),
          trailFilterProvider('profile_trail_$_bobHandle')
              .overrideWith(() => _StubFilter()),
          trailFilterProvider('profile_trail_@tester')
              .overrideWith(() => _StubFilter()),
          unitProvider.overrideWithValue('metric'),
          trailSyncProvider.overrideWith(() => _StubTrailSync()),
          ...overrides.cast(),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    container.listen(contentRefetchProvider, (_, _) {});
    await settle(tester);
    return container;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).first, text);
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
  }

  ScrollPosition listPosition(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  Future<void> scrollToEnd(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -500));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await settle(tester);
  }

  group('trails of a profile', () {
    Iterable<Object?> revealParams() => server
        .requestsOf('POST', _trailsPath)
        .map((r) => r.query['show_blocked']);

    testWidgets('a reveal sends show_blocked with every request and lists the '
        'items', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      server.profilePageSize = 4;
      await pump(
        tester,
        location: _trailsPath,
        revealed: 'actor-bob',
        size: const Size(800, 700),
      );

      expect(find.text('trail_1_of_bob'), findsOneWidget);
      expect(find.byTooltip('Map'), findsNothing);

      await scrollToEnd(tester);
      expect(find.text('trail_5_of_bob'), findsOneWidget);

      await search(tester, 'trail');

      final sent = server.requestsOf('POST', _trailsPath);
      expect(sent.length, greaterThanOrEqualTo(3));
      expect(revealParams(), everyElement('actor-bob'));
      await unmount(tester);
    });

    testWidgets('without a reveal nothing is sent and none of the items show', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester, location: _trailsPath);

      expect(server.requestsOf('POST', _trailsPath), isNotEmpty);
      expect(revealParams(), everyElement(isNull));
      expect(find.text('trail_1_of_bob'), findsNothing);
      expect(find.text('No public trails yet'), findsOneWidget);
      expect(find.byTooltip('Map'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the rows the server returns are all shown', (tester) async {
      server.respondWith('POST', _trailsPath, 200, {
        'hits': [for (final t in server.trails) t.toSearchHit()],
        'totalPages': 1,
      });
      await pump(tester, location: _trailsPath);

      expect(find.text('trail_1_of_bob'), findsOneWidget);
      expect(find.text('No public trails yet'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a block empties the screen once the reload is answered', (
      tester,
    ) async {
      final container = await pump(tester, location: _trailsPath);
      expect(find.text('trail_1_of_bob'), findsOneWidget);
      final requestsBefore = server.requestsOf('POST', _trailsPath).length;

      server.blockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('trail_1_of_bob'), findsNothing);
      expect(find.text('No public trails yet'), findsOneWidget);
      expect(
        server.requestsOf('POST', _trailsPath).length,
        greaterThan(requestsBefore),
      );
      await unmount(tester);
    });

    testWidgets('after a block the reload leaves no further page to load', (
      tester,
    ) async {
      server.profilePageSize = 2;
      final container = await pump(tester, location: _trailsPath);

      server.blockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('No public trails yet'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await unmount(tester);
    });

    testWidgets('a reveal keeps the rows of a remote profile', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      server.respondWith('POST', _trailsPath, 200, {
        'hits': [const TestTrail('trail_r_of_bob', 'remote-bob').toSearchHit()],
        'totalPages': 1,
      });
      await pump(tester, location: _trailsPath, revealed: 'actor-bob');

      expect(find.text('trail_r_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('an unblock brings the rows back', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester, location: _trailsPath);
      expect(find.text('trail_1_of_bob'), findsNothing);

      server.unblockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('trail_1_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload that fails after the signal keeps the rows', (
      tester,
    ) async {
      final container = await pump(tester, location: _trailsPath);
      expect(find.text('trail_1_of_bob'), findsOneWidget);
      server.respondWith('POST', _trailsPath, 500, {'message': 'broken'});

      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('trail_1_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload that fails without the signal shows the error', (
      tester,
    ) async {
      final container = await pump(tester, location: _trailsPath);
      server.respondWith('POST', _trailsPath, 500, {'message': 'broken'});

      container.invalidate(profileTrailsProvider(_bobHandle));
      await settle(tester);

      expect(find.text('trail_1_of_bob'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a reload after the signal keeps the loaded pages and the '
        'scroll position', (tester) async {
      server.trails.addAll([
        for (var i = 9; i <= 12; i++)
          TestTrail('trail_${i}_of_bob', 'actor-bob'),
      ]);
      server.profilePageSize = 4;
      final container = await pump(
        tester,
        location: _trailsPath,
        size: const Size(800, 700),
      );
      await scrollToEnd(tester);
      final offset = listPosition(tester).pixels;
      final extent = listPosition(tester).maxScrollExtent;
      final before = server.requestsOf('POST', _trailsPath).length;

      container.read(contentRefreshProvider.notifier).reload();
      await tester.pump(const Duration(milliseconds: 50));
      expect(listPosition(tester).pixels, offset);
      await settle(tester);

      expect(server.requestsOf('POST', _trailsPath).length, before + 3);
      expect(listPosition(tester).maxScrollExtent, extent);
      expect(listPosition(tester).pixels, offset);
      expect(find.text('trail_12_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload of the own trails without a connection keeps the '
        'rows of the server', (tester) async {
      server.trails.add(const TestTrail('trail_of_mine', 'actor-me'));
      final container = await pump(tester, location: '/profile/@tester/trails');
      expect(find.text('trail_of_mine'), findsOneWidget);
      server.respondWith('POST', '/profile/@tester/trails', 500);

      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('trail_of_mine'), findsOneWidget);
      expect(find.textContaining("saved on this device"), findsNothing);
      await unmount(tester);
    });

    testWidgets('an unsynced own trail shows', (tester) async {
      final unsynced = Trail.empty().copyWith(
        name: 'Unsynced Trail',
        id: '',
        localId: 'local-1-0',
        syncState: TrailSyncState.pending,
        author: 'actor-bob',
      );
      final state = ProfileTrailsState(
        trails: [unsynced],
        page: 1,
        perPage: kProfileSearchPerPage,
        totalPages: 1,
        offline: true,
        isOwnHandle: true,
      );
      await pump(
        tester,
        location: '/profile/@tester/trails',
        overrides: [
          profileTrailsProvider('@tester')
              .overrideWith(() => _StubOwnTrails(state)),
        ],
      );

      expect(find.text('Unsynced Trail'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('lists of a profile', () {
    Iterable<Object?> revealParams() => server
        .requestsOf('POST', _listsPath)
        .map((r) => r.query['show_blocked']);

    testWidgets('a reveal sends show_blocked with every request and lists the '
        'items', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      server.profilePageSize = 4;
      await pump(
        tester,
        location: _listsPath,
        revealed: 'actor-bob',
        size: const Size(800, 700),
      );

      expect(find.text('list_1_of_bob'), findsOneWidget);

      await scrollToEnd(tester);
      expect(find.text('list_5_of_bob'), findsOneWidget);

      await search(tester, 'list');

      expect(server.requestsOf('POST', _listsPath).length, greaterThan(2));
      expect(revealParams(), everyElement('actor-bob'));
      await unmount(tester);
    });

    testWidgets('without a reveal nothing is sent and none of the items show', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester, location: _listsPath);

      expect(server.requestsOf('POST', _listsPath), isNotEmpty);
      expect(revealParams(), everyElement(isNull));
      expect(find.text('list_1_of_bob'), findsNothing);
      expect(find.text('No public lists yet'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the rows the server returns are all shown', (tester) async {
      server.respondWith('POST', _listsPath, 200, {
        'hits': [for (final l in server.lists) l.toSearchHit()],
        'totalPages': 1,
      });
      await pump(tester, location: _listsPath);

      expect(find.text('list_1_of_bob'), findsOneWidget);
      expect(find.text('No public lists yet'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a block empties the screen once the reload is answered', (
      tester,
    ) async {
      final container = await pump(tester, location: _listsPath);
      expect(find.text('list_1_of_bob'), findsOneWidget);

      server.blockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('list_1_of_bob'), findsNothing);
      expect(find.text('No public lists yet'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('after a block the reload leaves no further page to load', (
      tester,
    ) async {
      server.profilePageSize = 2;
      final container = await pump(tester, location: _listsPath);

      server.blockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('No public lists yet'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await unmount(tester);
    });

    testWidgets('an unblock brings the rows back', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester, location: _listsPath);
      expect(find.text('list_1_of_bob'), findsNothing);

      server.unblockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('list_1_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload after the signal keeps the loaded pages and the '
        'scroll position', (tester) async {
      server.lists.addAll([
        for (var i = 9; i <= 12; i++) TestList('list_${i}_of_bob', 'actor-bob'),
      ]);
      server.profilePageSize = 4;
      final container = await pump(
        tester,
        location: _listsPath,
        size: const Size(800, 700),
      );
      await scrollToEnd(tester);
      final offset = listPosition(tester).pixels;
      final before = server.requestsOf('POST', _listsPath).length;

      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(server.requestsOf('POST', _listsPath).length, before + 3);
      expect(listPosition(tester).pixels, offset);
      expect(find.text('list_12_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload that fails after the signal keeps the rows', (
      tester,
    ) async {
      final container = await pump(tester, location: _listsPath);
      expect(find.text('list_1_of_bob'), findsOneWidget);
      server.respondWith('POST', _listsPath, 500, {'message': 'broken'});

      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('list_1_of_bob'), findsOneWidget);
      await unmount(tester);
    });
  });
}
