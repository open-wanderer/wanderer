// The lists screen, the follower and following lists and the library with a
// block set the test changes by hand. Content comes from the fake server;
// the screens, the paged providers and the refetch provider are the real ones.

import 'dart:async';
import 'dart:typed_data';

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
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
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

/// Passes requests on to the server and can keep the answer to the second
/// page of a list search back. The answer is worked out when the request
/// arrives, so it can be older than the block set it is delivered into.
class _PageGate implements HttpClientAdapter {
  _PageGate(this._inner);

  final ModerationTestServer _inner;
  Completer<void>? holdSecondPage;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final answer = await _inner.fetch(options, requestStream, cancelFuture);
    final data = options.data;
    final settings = data is Map ? data['options'] : null;
    final page = settings is Map ? settings['page'] : null;
    final gate = holdSecondPage;
    if (gate != null && options.path.endsWith('/search/lists') && page == 2) {
      await gate.future;
    }
    return answer;
  }

  @override
  void close({bool force = false}) {}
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
  late _PageGate gate;

  setUp(() {
    server = ModerationTestServer()
      ..addActor(_me)
      ..addActor(_alice)
      ..addActor(_bob)
      ..addActor(_carol);
    gate = _PageGate(server);
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget screen, {
    Set<String> blocked = const {},
    List<Override> overrides = const [],
    bool refetch = true,
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = gate;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_StubAuth.new),
          blockedUsersProvider.overrideWith(
            () => SettableBlockedUsers(blocked),
          ),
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
    container.listen(blockedUsersProvider, (_, _) {});
    if (refetch) container.listen(contentRefetchProvider, (_, _) {});
    await settle(tester);
    return container;
  }

  SettableBlockedUsers blocks(ProviderContainer c) =>
      c.read(blockedUsersProvider.notifier) as SettableBlockedUsers;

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

    testWidgets('a block removes the lists of that user, also when the reload '
        'fails', (tester) async {
      final container = await pump(tester, const ListScreen());
      expect(find.text('l-bob'), findsOneWidget);
      expect(find.text('l-eve'), findsOneWidget);

      server.respondWith('POST', '/search/lists', 500);
      blocks(container).set({'actor-bob'});
      await settle(tester);

      expect(find.text('l-bob'), findsNothing);
      expect(find.text('l-eve'), findsOneWidget);
      expect(find.text('No lists found'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a failed reload with no row left to show is an error, not a '
        'spinner', (tester) async {
      server.listPageSize = 20;
      server.lists
        ..clear()
        ..addAll([
          for (var i = 0; i < 20; i++) TestList('l-bob$i', 'actor-bob'),
          const TestList('l-eve', 'actor-eve'),
        ]);
      final container = await pump(tester, const ListScreen());
      expect(find.text('l-bob0'), findsOneWidget);
      expect(searches('/search/lists'), 1);

      server.respondWith('POST', '/search/lists', 500);
      blocks(container).set({'actor-bob'});
      await settle(tester);

      expect(find.text('l-bob0'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No lists found'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a reload that fails without a block still shows the error', (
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
      final container = await pump(
        tester,
        const ListScreen(),
        blocked: {'actor-bob'},
      );
      expect(find.text('l-bob'), findsNothing);

      server.unblockFor('user-me', 'actor-bob');
      blocks(container).set({});
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('l-bob'), findsOneWidget);
      expect(find.text('l-eve'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a page that arrives after the block shows nothing of that '
        'user', (tester) async {
      server.listPageSize = 1;
      server.lists
        ..clear()
        ..addAll(const [
          TestList('l-eve1', 'actor-eve'),
          TestList('l-bob1', 'actor-bob'),
          TestList('l-eve2', 'actor-eve'),
        ]);
      final held = Completer<void>();
      gate.holdSecondPage = held;
      final container = await pump(tester, const ListScreen(), refetch: false);
      expect(find.text('l-eve1'), findsOneWidget);

      blocks(container).set({'actor-bob'});
      held.complete();
      await settle(tester);

      expect(find.text('l-bob1'), findsNothing);
      expect(find.text('l-eve1'), findsOneWidget);
      expect(find.text('l-eve2'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a page with nothing but blocked users loads the next one', (
      tester,
    ) async {
      server.listPageSize = 2;
      server.lists
        ..clear()
        ..addAll(const [
          TestList('l-bob1', 'actor-bob'),
          TestList('l-bob2', 'actor-bob'),
          TestList('l-eve1', 'actor-eve'),
        ]);

      await pump(
        tester,
        const ListScreen(),
        blocked: {'actor-bob'},
        refetch: false,
      );

      expect(searches('/search/lists'), 2);
      expect(find.text('l-bob1'), findsNothing);
      expect(find.text('l-eve1'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('nothing left and no further page shows the empty state', (
      tester,
    ) async {
      server.lists
        ..clear()
        ..add(const TestList('l-bob1', 'actor-bob'));

      await pump(
        tester,
        const ListScreen(),
        blocked: {'actor-bob'},
        refetch: false,
      );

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

    testWidgets('a block removes that user, also when the reload fails', (
      tester,
    ) async {
      final container = await pump(tester, screen);
      expect(find.text('bob'), findsOneWidget);
      expect(find.text('carol'), findsOneWidget);

      server.respondWith('GET', '/profile/@alice@a.example/follows', 500);
      blocks(container).set({'actor-bob'});
      await settle(tester);

      expect(find.text('bob'), findsNothing);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a failed reload with no row left to show is an error, not a '
        'spinner', (tester) async {
      server.followsPageSize = 60;
      server.setFollows('@alice@a.example', 'followers', [
        ...List.filled(60, 'actor-bob'),
        'actor-carol',
      ]);
      final container = await pump(tester, screen);
      expect(find.text('bob'), findsWidgets);

      server.respondWith('GET', '/profile/@alice@a.example/follows', 500);
      blocks(container).set({'actor-bob'});
      await settle(tester);

      expect(find.text('bob'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('No followers yet'), findsNothing);
      await unmount(tester);
    });

    testWidgets('an unblock brings that user back', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester, screen, blocked: {'actor-bob'});
      expect(find.text('bob'), findsNothing);

      server.unblockFor('user-me', 'actor-bob');
      blocks(container).set({});
      container.read(contentRefreshProvider.notifier).reload();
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

      blocks(container).set({'actor-bob'});
      await settle(tester);

      expect(find.text('bob'), findsNothing);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a page that arrives after the block shows nothing of that '
        'user', (tester) async {
      server.followsPageSize = 1;
      server.setFollows('@alice@a.example', 'followers', [
        'actor-carol',
        'actor-bob',
      ]);
      final container = await pump(tester, screen, refetch: false);
      expect(find.text('carol'), findsOneWidget);

      blocks(container).set({'actor-bob'});
      await settle(tester);

      expect(find.text('bob'), findsNothing);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a page with nothing but blocked users loads the next one', (
      tester,
    ) async {
      server.followsPageSize = 1;
      server.setFollows('@alice@a.example', 'followers', [
        'actor-bob',
        'actor-carol',
      ]);

      await pump(tester, screen, blocked: {'actor-bob'}, refetch: false);

      expect(find.text('bob'), findsNothing);
      expect(find.text('carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('nothing left and no further page shows the empty state', (
      tester,
    ) async {
      server.setFollows('@alice@a.example', 'followers', ['actor-bob']);

      await pump(tester, screen, blocked: {'actor-bob'}, refetch: false);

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
      blocked: {'actor-bob'},
      overrides: [
        trailLibraryProvider.overrideWith(() => _StubLibrary([trail])),
        app_router.routerProvider.overrideWith(() => _StubRouter(router)),
      ],
    );

    expect(find.text('Downloaded from bob'), findsOneWidget);
    await unmount(tester);
  });
}
