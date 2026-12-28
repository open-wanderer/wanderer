// Mounts the real profile screen with the real map search. Only
// the HTTP adapter, the signed-in user and the store-bound providers are
// replaced.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre/maplibre.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/moderation/block_confirm_dialog.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/moderation/blocked_reveal_bar.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/profile/profile_lists_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/map_cluster_search_provider.dart';
import 'package:wanderer/provider/trail/map_trail_search_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/routes/profile_screen.dart';
import 'package:wanderer/theme/theme.dart';

import '../provider/moderation/moderation_test_server.dart';
import '../real_text.dart';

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

const _me = TestActor(id: 'actor-me', preferredUsername: 'tester');
const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  username: 'Bob Remote',
  domain: 'other.example',
  summary: 'Walks a lot.',
);
const _bobHandle = '@bob@other.example';

final _bounds = LngLatBounds(
  longitudeWest: 10.0,
  latitudeSouth: 46.0,
  longitudeEast: 12.0,
  latitudeNorth: 48.0,
);

void main() {
  late ModerationTestServer server;

  setUp(() {
    server = ModerationTestServer()
      ..addActor(_me)
      ..addActor(_bob)
      ..trails.addAll(const [
        TestTrail('trail_of_bob', 'actor-bob'),
        TestTrail('trail_of_eve', 'actor-eve'),
      ]);
  });

  Future<ProviderContainer> pumpProfile(
    WidgetTester tester, {
    String location = '/profile/$_bobHandle',
    Size size = const Size(1080, 4000),
    double textScale = 1.0,
    ThemeData? theme,
    Duration? Function(int, Object)? retry,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(
          path: '/profile/:handle',
          builder: (context, state) =>
              ProfileScreen(handle: state.pathParameters['handle']),
        ),
        GoRoute(
          path: '/profile/:handle/trails',
          builder: (context, state) =>
              Scaffold(body: Text('trails extra=${state.extra}')),
        ),
        GoRoute(
          path: '/profile/:handle/lists',
          builder: (context, state) =>
              Scaffold(body: Text('lists extra=${state.extra}')),
        ),
        GoRoute(
          path: '/elsewhere',
          builder: (context, state) => const Scaffold(body: Text('elsewhere')),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        retry: retry,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_StubAuth.new),
          unitProvider.overrideWithValue('metric'),
          trailSyncProvider.overrideWith(() => _StubTrailSync()),
        ],
        child: MaterialApp.router(
          theme: theme,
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
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
    );
    container.listen(contentRefetchProvider, (_, _) {});
    return container;
  }

  final menuButton = find.byWidgetPredicate((w) => w is PopupMenuButton);

  /// Pumps for a while instead of waiting for the frames to stop, which they
  /// never do while a skeleton shimmers.
  Future<void> idle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> openMenu(WidgetTester tester, {bool quiet = true}) async {
    await tester.tap(menuButton);
    quiet ? await tester.pumpAndSettle() : await idle(tester);
  }

  Finder menuItem(String label) => find.widgetWithText(ListTile, label);

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AlertDialog), matching: finder);

  Future<void> blockFromMenu(WidgetTester tester, {bool quiet = true}) async {
    await openMenu(tester, quiet: quiet);
    await tester.tap(menuItem('Block user'));
    quiet ? await tester.pumpAndSettle() : await idle(tester);
    await tester.tap(inDialog(find.text('Block user')));
    quiet ? await tester.pumpAndSettle() : await idle(tester);
  }

  List<String> toastTexts(ProviderContainer container) => [
    for (final t in container.read(toastProvider)) t.text,
  ];

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('the menu is offered on another profile and not on the own one', (
    tester,
  ) async {
    await pumpProfile(tester);
    expect(menuButton, findsOneWidget);
    await unmount(tester);

    // The own profile opened by handle: the route does not say whose it is,
    // the actor id does.
    await pumpProfile(tester, location: '/profile/@tester');
    expect(find.text('tester'), findsWidgets);
    expect(menuButton, findsNothing);
    await unmount(tester);
  });

  testWidgets('declining the dialog sends nothing and keeps the profile', (
    tester,
  ) async {
    await pumpProfile(tester);

    await openMenu(tester);
    await tester.tap(menuItem('Block user'));
    await tester.pumpAndSettle();
    expect(find.text('Block $_bobHandle?'), findsOneWidget);

    await tester.tap(find.text("Don't block user"));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(server.requestsOf('PUT', '/block'), isEmpty);
    expect(find.text('Followers'), findsOneWidget);
    expect(find.byType(BlockedNotice), findsNothing);
    expect(server.blockedBy('user-me'), isEmpty);
    await unmount(tester);
  });

  testWidgets('blocking switches the profile to the notice in place', (
    tester,
  ) async {
    final container = await pumpProfile(tester);
    expect(find.text('Followers'), findsOneWidget);
    expect(find.text('Walks a lot.'), findsOneWidget);
    expect(find.textContaining('Joined'), findsOneWidget);

    await blockFromMenu(tester);

    final puts = server.requestsOf('PUT', '/block');
    expect(puts, hasLength(1));
    expect((puts.single.body as Map)['blocked'], 'actor-bob');

    expect(find.text('You blocked this user'), findsOneWidget);
    expect(
      find.text('Their profile, trails and statistics are hidden from you.'),
      findsOneWidget,
    );
    expect(find.text('Followers'), findsNothing);
    expect(find.text('Walks a lot.'), findsNothing);
    expect(find.text('Feed'), findsNothing);
    expect(find.textContaining('Joined'), findsNothing);
    expect(find.text('Bob Remote'), findsWidgets);
    expect(toastTexts(container), isEmpty);

    await openMenu(tester);
    expect(menuItem('Unblock user'), findsOneWidget);
    expect(menuItem('Block user'), findsNothing);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();

    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focused),
        matching: find.text('You blocked this user'),
      ),
      findsOneWidget,
    );
    await unmount(tester);
  });

  testWidgets('a block removes the trails of that user from the map list', (
    tester,
  ) async {
    final container = await pumpProfile(tester);
    final search = mapTrailSearchProvider(authorId: null, filterId: 'map');
    container.listen(search, (_, _) {});

    container.read(search.notifier).searchInBounds(_bounds);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(container.read(search).value!.map((t) => t.id), [
      'trail_of_bob',
      'trail_of_eve',
    ]);
    final searchesBefore = server.requestsOf('POST', '/search/trails').length;

    await blockFromMenu(tester);

    expect(container.read(search).value!.map((t) => t.id), ['trail_of_eve']);
    await tester.pumpAndSettle();
    expect(
      server.requestsOf('POST', '/search/trails').length,
      greaterThan(searchesBefore),
    );
    expect(container.read(search).value!.map((t) => t.id), ['trail_of_eve']);
    await unmount(tester);
  });

  testWidgets('a search answer is shown as the server returned it', (
    tester,
  ) async {
    server.blockFor('user-me', 'actor-bob');
    server.respondWith('POST', '/search/trails', 200, {
      'hits': [for (final t in server.trails) t.toSearchHit()],
    });
    final container = await pumpProfile(tester);
    final search = mapTrailSearchProvider(authorId: null, filterId: 'map');
    container.listen(search, (_, _) {});

    container.read(search.notifier).searchInBounds(_bounds);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(container.read(search).value!.map((t) => t.id), [
      'trail_of_bob',
      'trail_of_eve',
    ]);
    await unmount(tester);
  });

  testWidgets('a block and an unblock refresh the map markers', (tester) async {
    final container = await pumpProfile(tester);
    final clusters = mapClusterSearchProvider(authorId: null, filterId: 'map');
    container.listen(clusters, (_, _) {});
    container.read(clusters.notifier).searchInBounds(_bounds, 12);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    List<Object?> markerIds() => [
      for (final f in container.read(clusters).value!['features'] as List)
        ((f as Map)['properties'] as Map)['id'],
    ];
    expect(markerIds(), ['trail_of_bob', 'trail_of_eve']);

    await blockFromMenu(tester);
    expect(markerIds(), ['trail_of_eve']);

    await tester.tap(
      find.descendant(
        of: find.byType(BlockedNotice),
        matching: find.text('Unblock user'),
      ),
    );
    await tester.pumpAndSettle();
    expect(markerIds(), ['trail_of_bob', 'trail_of_eve']);
    await unmount(tester);
  });

  testWidgets('unblocking brings the content and the map trails back', (
    tester,
  ) async {
    server.blockFor('user-me', 'actor-bob');
    final container = await pumpProfile(tester);
    final search = mapTrailSearchProvider(authorId: null, filterId: 'map');
    container.listen(search, (_, _) {});
    container.read(search.notifier).searchInBounds(_bounds);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(container.read(search).value!.map((t) => t.id), ['trail_of_eve']);

    expect(find.byType(BlockedNotice), findsOneWidget);
    const blockId = 'blk000000000001';

    await tester.tap(
      find.descendant(
        of: find.byType(BlockedNotice),
        matching: find.text('Unblock user'),
      ),
    );
    await tester.pumpAndSettle();

    final deletes = server.requestsOf('DELETE', '/block/');
    expect(deletes, hasLength(1));
    expect(deletes.single.path, '/block/$blockId');
    expect(
      server
          .requestsOf('GET', '/profile/$_bobHandle')
          .where((r) => r.path == '/profile/$_bobHandle'),
      hasLength(2),
      reason: 'the profile is read again after an unblock',
    );
    expect(find.byType(BlockedNotice), findsNothing);
    expect(find.text('Followers'), findsOneWidget);
    expect(find.text('Walks a lot.'), findsOneWidget);
    expect(toastTexts(container), ['Unblocked $_bobHandle.']);
    expect(container.read(search).value!.map((t) => t.id), [
      'trail_of_bob',
      'trail_of_eve',
    ]);
    await unmount(tester);
  });

  testWidgets('a failed block closes the dialog and keeps the profile', (
    tester,
  ) async {
    final container = await pumpProfile(tester);
    server.respondWith('PUT', '/block', 500, {'message': 'broken'});

    await blockFromMenu(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(BlockedNotice), findsNothing);
    expect(find.text('Followers'), findsOneWidget);
    expect(toastTexts(container), [
      'The user could not be blocked. Please try again.',
    ]);
    expect(server.blockedBy('user-me'), isEmpty);
    await unmount(tester);
  });

  testWidgets('the block limit has its own message', (tester) async {
    final container = await pumpProfile(tester);
    server.respondWith('PUT', '/block', 400, {
      'status': 400,
      'data': {
        'blocked': {'code': 'block_limit'},
      },
    });

    await blockFromMenu(tester);

    expect(toastTexts(container), [
      'You can block up to 2,000 users. Unblock someone before blocking '
          'another.',
    ]);
    await unmount(tester);
  });

  testWidgets('the dialog cannot be closed while the block is sent', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpProfile(tester);
    final gate = server.hold('PUT', '/block');

    await openMenu(tester);
    await tester.tap(menuItem('Block user'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog(find.text('Block user')));
    await tester.pump(const Duration(milliseconds: 100));

    final deny = tester.widget<TextButton>(
      find.widgetWithText(TextButton, "Don't block user"),
    );
    final confirm = tester.widget<ElevatedButton>(
      inDialog(find.byType(ElevatedButton)),
    );
    expect(deny.onPressed, isNull);
    expect(confirm.onPressed, isNull);
    expect(find.bySemanticsLabel('Blocking user'), findsOneWidget);

    await tester.tapAt(const Offset(2, 2));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(AlertDialog), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(BlockedNotice), findsOneWidget);
    semantics.dispose();
    await unmount(tester);
  });

  testWidgets('offline, block and unblock send nothing', (tester) async {
    final container = await pumpProfile(tester);
    container.read(onlineStatusProvider.notifier).markOffline();

    await openMenu(tester);
    await tester.tap(menuItem('Block user'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(toastTexts(container), [
      "You're offline — try again once you're back online.",
    ]);
    expect(server.requestsOf('PUT', '/block'), isEmpty);
    await unmount(tester);

    server.blockFor('user-me', 'actor-bob');
    final blocked = await pumpProfile(tester);
    blocked.read(onlineStatusProvider.notifier).markOffline();
    await tester.tap(
      find.descendant(
        of: find.byType(BlockedNotice),
        matching: find.text('Unblock user'),
      ),
    );
    await tester.pumpAndSettle();

    expect(server.requestsOf('DELETE', '/block/'), isEmpty);
    expect(toastTexts(blocked), [
      "You're offline — try again once you're back online.",
    ]);
    expect(find.byType(BlockedNotice), findsOneWidget);
    await unmount(tester);
  });

  testWidgets(
    'a long handle at large text overflows neither dialog nor notice',
    (tester) async {
      final longName = 'a' * 60;
      final handle = '@$longName@other.example';
      server.addActor(
        TestActor(
          id: 'actor-long',
          preferredUsername: longName,
          domain: 'other.example',
        ),
      );

      tester.view.physicalSize = const Size(320, 1200);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showBlockConfirmDialog(
                context,
                acct: handle,
                onConfirm: () async => true,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text("Don't block user"));
      await tester.pumpAndSettle();
      await unmount(tester);

      server.blockFor('user-me', 'actor-long');
      await pumpProfile(
        tester,
        location: '/profile/$handle',
        size: const Size(320, 1200),
        textScale: 2.0,
      );
      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    },
  );

  group('the count cards and the follow button', () {
    setUpAll(loadAppFont);

    Future<void> pumpAt(WidgetTester tester, double width, double scale) =>
        pumpProfile(
          tester,
          size: Size(width, 2400),
          textScale: scale,
          theme: AppTheme.createTheme(Brightness.light),
        );

    final button = find.widgetWithText(ElevatedButton, 'Follow');

    for (final (width, scale) in [
      (402.0, 1.0),
      (390.0, 1.0),
      (360.0, 1.0),
      (320.0, 1.0),
      (402.0, 2.0),
      (320.0, 2.0),
    ]) {
      testWidgets('fit at $width dp and text scale $scale', (tester) async {
        await pumpAt(tester, width, scale);

        expect(tester.takeException(), isNull);
        for (final label in ['Followers', 'Following', 'Follow', 'Trails']) {
          expect(lineCount(tester, find.text(label).first), 1, reason: label);
        }
        await unmount(tester);
      });
    }

    testWidgets('share one row on a phone at normal text size', (tester) async {
      await pumpAt(tester, 390, 1);

      final followers = tester.getCenter(find.text('Followers')).dy;
      expect(tester.getCenter(find.text('Following')).dy, followers);
      expect(tester.getCenter(button).dy, closeTo(followers, 20));
      await unmount(tester);
    });

    testWidgets('leave the name in the collapsed bar beside the menu', (
      tester,
    ) async {
      server.addActor(
        const TestActor(
          id: 'actor-long',
          preferredUsername: 'a_rather_long_user_name',
          domain: 'a-long-host-name.example.org',
        ),
      );
      await pumpProfile(
        tester,
        location:
            '/profile/@a_rather_long_user_name@a-long-host-name.example.org',
        size: const Size(320, 600),
        textScale: 2.0,
        theme: AppTheme.createTheme(Brightness.light),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final title = find
          .descendant(
            of: find.byType(FlexibleSpaceBar),
            matching: find.text('a_rather_long_user_name'),
          )
          .last;
      expect(tester.getTopLeft(title).dy, greaterThanOrEqualTo(0));
      expect(
        tester.getTopRight(title).dx,
        lessThanOrEqualTo(tester.getTopLeft(menuButton).dx),
      );
      await unmount(tester);
    });

    testWidgets('stack when large text leaves no room', (tester) async {
      await pumpAt(tester, 320, 2);

      final followers = tester.getCenter(find.text('Followers')).dy;
      final following = tester.getCenter(find.text('Following')).dy;
      expect(following, greaterThan(followers + 40));
      expect(tester.getCenter(button).dy, greaterThan(following + 40));
      await unmount(tester);
    });
  });

  group('the profile decides from the actor', () {
    final profilePath = '/profile/$_bobHandle';

    testWidgets('an actor without viewer_block shows the profile', (
      tester,
    ) async {
      await pumpProfile(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Followers'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('an actor with viewer_block shows the notice', (tester) async {
      server.blockFor('user-me', 'actor-bob');

      await pumpProfile(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.text('Followers'), findsNothing);
      await unmount(tester);
    });

    testWidgets('the menu offers Unblock user from the actor and lifts the '
        'block it names', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      await pumpProfile(tester);

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await tester.tap(menuItem('Unblock user'));
      await tester.pumpAndSettle();

      final deletes = server.requestsOf('DELETE', '/block/');
      expect(deletes.map((r) => r.path), ['/block/blk000000000001']);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Followers'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the menu offers Block user on an actor without viewer_block', (
      tester,
    ) async {
      await pumpProfile(tester);

      await openMenu(tester);
      expect(menuItem('Block user'), findsOneWidget);
      expect(menuItem('Unblock user'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a block made from the menu switches the screen before the '
        'profile is read again', (tester) async {
      await pumpProfile(tester);
      final reload = server.hold('GET', profilePath);

      await blockFromMenu(tester, quiet: false);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Followers'), findsNothing);
      await openMenu(tester, quiet: false);
      expect(menuItem('Unblock user'), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await idle(tester);

      reload.complete();
      await idle(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Unblock user in that menu lifts the block the action made', (
      tester,
    ) async {
      await pumpProfile(tester);
      final reload = server.hold('GET', profilePath);
      await blockFromMenu(tester, quiet: false);

      await openMenu(tester, quiet: false);
      await tester.tap(menuItem('Unblock user'));
      await idle(tester);

      expect(server.requestsOf('DELETE', '/block/').map((r) => r.path), [
        '/block/blk000000000001',
      ]);
      reload.complete();
      await idle(tester);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Followers'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('an unblock switches the screen before the profile is read '
        'again', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      await pumpProfile(tester);
      final reload = server.hold('GET', profilePath);

      await tester.tap(
        find.descendant(
          of: find.byType(BlockedNotice),
          matching: find.text('Unblock user'),
        ),
      );
      await idle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Followers'), findsOneWidget);
      reload.complete();
      await idle(tester);
      expect(find.byType(BlockedNotice), findsNothing);
      await unmount(tester);
    });

    testWidgets('a block made here ends when a later load shows none', (
      tester,
    ) async {
      final container = await pumpProfile(tester);
      await blockFromMenu(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      server.unblockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await tester.pumpAndSettle();

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Followers'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a load that fails keeps the notice on screen', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pumpProfile(tester, retry: (_, _) => null);
      server.respondWith('GET', profilePath, 500, {'message': 'broken'});

      container.read(contentRefreshProvider.notifier).reload();
      await tester.pumpAndSettle();

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(WandererError), findsNothing);
      await unmount(tester);
    });

    testWidgets('the own profile never shows the notice', (tester) async {
      server.blockFor('user-me', 'actor-me');

      await pumpProfile(tester, location: '/profile/@tester');

      expect(find.byType(BlockedNotice), findsNothing);
      await unmount(tester);
    });
  });

  group('a reload that fails', () {
    // Two retries, as the app allows.
    Duration? retry(int count, Object error) =>
        count >= 2 ? null : Duration(milliseconds: 400 * (1 << count));

    testWidgets('keeps the lists, the feed and the follow button', (
      tester,
    ) async {
      server.lists.add(const TestList('list_a_of_bob', 'actor-bob'));
      final container = await pumpProfile(tester, retry: retry);
      final shown = find.text('list_a_of_bob').evaluate().length;
      // The preview card and the feed card.
      expect(shown, 2);
      expect(find.text('Follow'), findsOneWidget);

      server
        ..respondWith('GET', '/profile/$_bobHandle/feed', 500)
        ..respondWith('POST', '/profile/$_bobHandle/lists', 500)
        ..respondWith('GET', '/follow', 500);
      container.read(contentRefreshProvider.notifier).reload();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('list_a_of_bob'), findsNWidgets(shown));
      expect(find.text('Follow'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await idle(tester);

      expect(find.text('list_a_of_bob'), findsNWidgets(shown));
      expect(find.text('Follow'), findsOneWidget);
      expect(find.byType(WandererError), findsNothing);
      await unmount(tester);
    });
  });

  group('Show anyway on a profile', () {
    const bobFeedPath = '/profile/$_bobHandle/feed';
    const actorId = 'actor-bob';

    setUp(() {
      server
        ..lists.addAll(const [
          TestList('list_a_of_bob', 'actor-bob'),
          TestList('list_b_of_bob', 'actor-bob'),
          TestList('list_c_of_bob', 'actor-bob'),
        ])
        ..blockFor('user-me', actorId);
    });

    Finder inNotice(String text) => find.descendant(
      of: find.byType(BlockedNotice),
      matching: find.text(text),
    );

    Future<void> showAnyway(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Show anyway'));
      await tester.pump();
      await tester.tap(find.text('Show anyway'));
      await tester.pumpAndSettle();
    }

    bool revealedProvidersExist(ProviderContainer container) =>
        container.exists(profileFeedProvider(_bobHandle, showBlocked: actorId));

    testWidgets('the notice offers it and sends no content request', (
      tester,
    ) async {
      await pumpProfile(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.text('Show anyway'), findsOneWidget);
      expect(server.requestsOf('GET', bobFeedPath), isEmpty);
      expect(server.requestsOf('POST', '/profile/$_bobHandle/lists'), isEmpty);
      await unmount(tester);
    });

    testWidgets('loads feed and lists with the actor id and shows the bar', (
      tester,
    ) async {
      await pumpProfile(tester);

      await showAnyway(tester);

      final feed = server.requestsOf('GET', bobFeedPath);
      expect(feed, isNotEmpty);
      expect(feed.map((r) => r.query['show_blocked']), everyElement(actorId));
      final lists = server.requestsOf('POST', '/profile/$_bobHandle/lists');
      expect(lists, isNotEmpty);
      expect(lists.map((r) => r.query['show_blocked']), everyElement(actorId));

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.byType(BlockedRevealBar), findsOneWidget);
      expect(
        find.text(
          'You blocked this user. Some of their content is shown for now. '
          'Summit logs and counts are not included.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Joined'), findsOneWidget);
      expect(find.text('Follow'), findsNothing);
      expect(find.text('Following'), findsOneWidget, reason: 'the count card');
      expect(find.text('list_a_of_bob'), findsWidgets);
      await unmount(tester);
    });

    testWidgets('the menu offers Unblock user and the bar sits first', (
      tester,
    ) async {
      await pumpProfile(tester);
      await showAnyway(tester);

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();

      final bar = tester.getTopLeft(find.byType(BlockedRevealBar)).dy;
      expect(bar, lessThan(tester.getTopLeft(find.text('Followers')).dy));
      await unmount(tester);
    });

    testWidgets('the next page of the feed carries it too', (tester) async {
      server.profilePageSize = 1;
      await pumpProfile(tester, size: const Size(800, 700));
      await showAnyway(tester);
      expect(
        server.requestsOf('GET', bobFeedPath).map((r) => r.query['page']),
        ['1'],
      );

      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();

      final feed = server.requestsOf('GET', bobFeedPath);
      expect(feed.map((r) => r.query['page']), contains('2'));
      expect(feed.map((r) => r.query['show_blocked']), everyElement(actorId));
      await unmount(tester);
    });

    testWidgets('pull to refresh keeps the revealed content', (tester) async {
      await pumpProfile(tester, size: const Size(800, 700));
      await showAnyway(tester);
      final before = server.requestsOf('GET', bobFeedPath).length;

      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();

      final feed = server.requestsOf('GET', bobFeedPath);
      expect(feed.length, greaterThan(before));
      expect(feed.map((r) => r.query['show_blocked']), everyElement(actorId));
      expect(find.byType(BlockedRevealBar), findsOneWidget);
      expect(find.text('list_a_of_bob'), findsWidgets);
      await unmount(tester);
    });

    testWidgets('the trails and lists of a revealed profile get the reveal', (
      tester,
    ) async {
      await pumpProfile(tester);
      await showAnyway(tester);

      await tester.tap(find.text('Trails').first);
      await tester.pumpAndSettle();
      expect(find.text('trails extra=actor-bob'), findsOneWidget);

      GoRouter.of(tester.element(find.byType(Scaffold))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      expect(find.text('lists extra=actor-bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the trails and lists of an ordinary profile get no reveal', (
      tester,
    ) async {
      server.unblockFor('user-me', actorId);
      await pumpProfile(tester);

      await tester.tap(find.text('Trails').first);
      await tester.pumpAndSettle();
      expect(find.text('trails extra=null'), findsOneWidget);

      GoRouter.of(tester.element(find.byType(Scaffold))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lists').first);
      await tester.pumpAndSettle();
      expect(find.text('lists extra=null'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Hide content again drops the content and the data', (
      tester,
    ) async {
      final container = await pumpProfile(tester);
      await showAnyway(tester);
      expect(revealedProvidersExist(container), isTrue);

      await tester.tap(find.text('Hide content again'));
      await tester.pumpAndSettle();

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.text('list_a_of_bob'), findsNothing);
      expect(revealedProvidersExist(container), isFalse);
      expect(
        container.exists(
          profileListsProvider(_bobHandle, showBlocked: actorId),
        ),
        isFalse,
      );
      await unmount(tester);
    });

    testWidgets('leaving the screen and coming back shows the notice', (
      tester,
    ) async {
      final container = await pumpProfile(tester);
      await showAnyway(tester);
      expect(revealedProvidersExist(container), isTrue);
      final router = GoRouter.of(tester.element(find.byType(Scaffold)));

      router.go('/elsewhere');
      await tester.pumpAndSettle();
      expect(find.text('elsewhere'), findsOneWidget);
      expect(revealedProvidersExist(container), isFalse);

      router.go('/profile/$_bobHandle');
      await tester.pumpAndSettle();
      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(revealedProvidersExist(container), isFalse);
      await unmount(tester);
    });

    testWidgets('a 404 on the feed shows the unavailable line', (tester) async {
      await pumpProfile(tester, retry: (_, _) => null);
      server.respondWith('GET', bobFeedPath, 404, {'message': 'gone'});

      await showAnyway(tester);

      expect(
        inNotice(
          'This content is no longer available. It may have been deleted, or '
          'a share from this user ended when you blocked them.',
        ),
        findsOneWidget,
      );
      expect(find.text('Show anyway'), findsNothing);
      expect(inNotice('Unblock user'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a 500 on the feed shows the retry line and a new try works', (
      tester,
    ) async {
      await pumpProfile(tester, retry: (_, _) => null);
      server.respondWith('GET', bobFeedPath, 500, {'message': 'broken'});

      await showAnyway(tester);
      expect(
        inNotice('The content could not be loaded. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('Show anyway'), findsOneWidget);

      server.clearOverrides();
      await showAnyway(tester);
      expect(find.byType(BlockedRevealBar), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a failing feed ends in the retry line with the retries of the '
        'app', (tester) async {
      await pumpProfile(
        tester,
        retry: (count, _) =>
            count >= 2 ? null : Duration(milliseconds: 400 * (1 << count)),
      );
      server.respondWith('GET', bobFeedPath, 500, {'message': 'broken'});

      await tester.ensureVisible(find.text('Show anyway'));
      await tester.tap(find.text('Show anyway'));
      await tester.pump();
      expect(find.byType(BlockedNotice), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();

      expect(
        inNotice('The content could not be loaded. Please try again.'),
        findsOneWidget,
      );
      expect(
        server.requestsOf('GET', bobFeedPath),
        hasLength(3),
        reason: 'one request and two retries',
      );
      await unmount(tester);
    });

    testWidgets('Unblock user on the bar shows the ordinary profile', (
      tester,
    ) async {
      await pumpProfile(tester);
      await showAnyway(tester);

      await tester.tap(
        find.descendant(
          of: find.byType(BlockedRevealBar),
          matching: find.text('Unblock user'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Follow'), findsOneWidget);
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        find.descendant(
          of: find.byElementPredicate((e) => e == focused),
          matching: find.text('Bob Remote'),
        ),
        findsOneWidget,
      );
      await unmount(tester);
    });

    testWidgets('an unblock from another device ends the reveal', (
      tester,
    ) async {
      final container = await pumpProfile(tester);
      await showAnyway(tester);

      server.unblockFor('user-me', actorId);
      container.read(contentRefreshProvider.notifier).reload();
      await tester.pumpAndSettle();

      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Follow'), findsOneWidget);

      server.blockFor('user-me', actorId);
      container.read(contentRefreshProvider.notifier).reload();
      await tester.pumpAndSettle();
      expect(find.byType(BlockedNotice), findsOneWidget);
      await unmount(tester);
    });
  });
}
