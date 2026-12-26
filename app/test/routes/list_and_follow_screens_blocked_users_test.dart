// The lists screen, the follower and following lists and the library. Content
// comes from the fake server, which leaves out what the account blocked; the
// screens, the paged providers and the refetch provider are the real ones.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/list/list_search_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/router_provider.dart' as app_router;
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/routes/library_screen.dart';
import 'package:wanderer/routes/list_screen.dart';
import 'package:wanderer/routes/profile_follow_screen.dart';

import '../provider/moderation/moderation_test_server.dart';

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

class _StubRouter extends app_router.Router {
  _StubRouter(this._router);

  final GoRouter _router;

  @override
  GoRouter build() => _router;
}

class _StubLibrary extends TrailLibraryNotifier {
  _StubLibrary(this._trails);

  final List<Trail> _trails;

  @override
  List<Trail> build() => _trails;
}

const _me = TestActor(id: 'actor-me', preferredUsername: 'tester');
const _alice = TestActor(
  id: 'actor-alice',
  preferredUsername: 'alice',
  domain: 'a.example',
);
const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  domain: 'b.example',
);
const _carol = TestActor(
  id: 'actor-carol',
  preferredUsername: 'carol',
  domain: 'c.example',
);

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
      ..addActor(_alice)
      ..addActor(_bob)
      ..addActor(_carol);
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget screen, {
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_StubAuth.new),
          unitProvider.overrideWithValue('metric'),
          ...overrides,
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(body: screen),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    container.listen(contentRefetchProvider, (_, _) {});
    await settle(tester);
    return container;
  }

  void reload(ProviderContainer c) =>
      c.read(contentRefreshProvider.notifier).reload();

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  int searches(String path) => server.requestsOf('POST', path).length;

  group('lists screen', () {
    setUp(() {
      server.lists.addAll(const [
        TestList('l-bob', 'actor-bob'),
        TestList('l-eve', 'actor-eve'),
      ]);
    });

    testWidgets('a block removes the lists of that user once the reload is '
        'answered', (tester) async {
      final container = await pump(tester, const ListScreen());
      expect(find.text('l-bob'), findsOneWidget);
      expect(find.text('l-eve'), findsOneWidget);
      final before = searches('/search/lists');

      server.blockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);

      expect(find.text('l-bob'), findsNothing);
      expect(find.text('l-eve'), findsOneWidget);
      expect(searches('/search/lists'), greaterThan(before));
      await unmount(tester);
    });

    testWidgets('the lists the server returns are all shown', (tester) async {
      await pump(tester, const ListScreen());

      expect(find.text('l-bob'), findsOneWidget);
      expect(find.text('l-eve'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload that fails after the signal keeps the rows', (
      tester,
    ) async {
      final container = await pump(tester, const ListScreen());
      expect(find.text('l-bob'), findsOneWidget);

      server.respondWith('POST', '/search/lists', 500);
      reload(container);
      await settle(tester);

      expect(find.text('l-bob'), findsOneWidget);
      expect(find.text('l-eve'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload that fails without the signal shows the error', (
      tester,
    ) async {
      final container = await pump(tester, const ListScreen());

      server.respondWith('POST', '/search/lists', 500);
      container.invalidate(listSearchProvider);
      await settle(tester);

      expect(find.text('l-eve'), findsNothing);
      await unmount(tester);
    });

    testWidgets('an unblock brings the lists back', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester, const ListScreen());
      expect(find.text('l-bob'), findsNothing);

      server.unblockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);

      expect(find.text('l-bob'), findsOneWidget);
      expect(find.text('l-eve'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a page that does not fill the screen loads the next one', (
      tester,
    ) async {
      server.listPageSize = 1;
      server.lists
        ..clear()
        ..addAll(const [
          TestList('l-eve1', 'actor-eve'),
          TestList('l-eve2', 'actor-eve'),
          TestList('l-eve3', 'actor-eve'),
        ]);

      await pump(tester, const ListScreen());

      expect(searches('/search/lists'), 3);
      expect(find.text('l-eve1'), findsOneWidget);
      expect(find.text('l-eve3'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload after the signal keeps the loaded pages and the '
        'scroll position', (tester) async {
      server.listPageSize = 8;
      server.lists
        ..clear()
        ..addAll([
          for (var i = 1; i <= 24; i++) TestList('l-eve$i', 'actor-eve'),
        ]);
      final container = await pump(tester, const ListScreen());
      ScrollPosition position() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView).last,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      for (var i = 0; i < 12; i++) {
        await tester.drag(find.byType(ListView).last, const Offset(0, -900));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle(tester);
      final offset = position().pixels;
      final extent = position().maxScrollExtent;
      final before = searches('/search/lists');

      reload(container);
      await tester.pump(const Duration(milliseconds: 50));
      expect(position().pixels, offset);
      await settle(tester);

      expect(searches('/search/lists'), before + 3);
      expect(position().pixels, offset);
      expect(position().maxScrollExtent, extent);
      await unmount(tester);
    });

    testWidgets('nothing left and no further page shows the empty state', (
      tester,
    ) async {
      server.lists
        ..clear()
        ..add(const TestList('l-bob1', 'actor-bob'));
      server.blockFor('user-me', 'actor-bob');

      await pump(tester, const ListScreen());

      expect(find.text('No lists found'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(searches('/search/lists'), 1);
      await unmount(tester);
    });
  });

  group('follower and following lists', () {
    const screen = ProfileFollowScreen(
      handle: '@alice@a.example',
      type: 'followers',
    );

    setUp(() {
      server.setFollows('@alice@a.example', 'followers', [
        'actor-bob',
        'actor-carol',
      ]);
    });

    testWidgets('a block removes that user once the reload is answered', (
      tester,
    ) async {
      final container = await pump(tester, screen);
      expect(find.text('bob'), findsOneWidget);
      expect(find.text('carol'), findsOneWidget);

      server.blockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);

      expect(find.text('bob'), findsNothing);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the users the server returns are all shown', (tester) async {
      await pump(tester, screen);

      expect(find.text('bob'), findsOneWidget);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a reload that fails after the signal keeps the rows', (
      tester,
    ) async {
      final container = await pump(tester, screen);
      expect(find.text('bob'), findsOneWidget);

      server.respondWith('GET', '/profile/@alice@a.example/follows', 500);
      reload(container);
      await settle(tester);

      expect(find.text('bob'), findsOneWidget);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('an unblock brings that user back', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester, screen);
      expect(find.text('bob'), findsNothing);

      server.unblockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);

      expect(find.text('bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the following list behaves the same', (tester) async {
      server.setFollows('@alice@a.example', 'following', [
        'actor-bob',
        'actor-carol',
      ]);
      final container = await pump(
        tester,
        const ProfileFollowScreen(
          handle: '@alice@a.example',
          type: 'following',
        ),
      );
      expect(find.text('bob'), findsOneWidget);

      server.blockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);

      expect(find.text('bob'), findsNothing);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a page that does not fill the screen loads the next one', (
      tester,
    ) async {
      server.followsPageSize = 1;

      await pump(tester, screen);

      expect(find.text('bob'), findsOneWidget);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('nothing left and no further page shows the empty state', (
      tester,
    ) async {
      server.setFollows('@alice@a.example', 'followers', ['actor-bob']);
      server.blockFor('user-me', 'actor-bob');

      await pump(tester, screen);

      expect(find.text('No followers yet'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await unmount(tester);
    });
  });

  testWidgets('the library still lists a downloaded trail of a blocked user', (
    tester,
  ) async {
    final trail = Trail.empty().copyWith(
      id: 'trail-bob',
      name: 'Downloaded from bob',
      author: 'actor-bob',
    );
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => const Scaffold())],
    );

    await pump(
      tester,
      const LibraryScreen(),
      overrides: [
        trailLibraryProvider.overrideWith(() => _StubLibrary([trail])),
        app_router.routerProvider.overrideWith(() => _StubRouter(router)),
      ],
    );

    expect(find.text('Downloaded from bob'), findsOneWidget);
    await unmount(tester);
  });
}
