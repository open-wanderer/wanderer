// The list detail screen and its full-screen map with the real providers and a
// fake server. Only the signed-in user and the map style
// are replaced.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:objectbox/objectbox.dart';
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/moderation/blocked_reveal_bar.dart';
import 'package:wanderer/components/trail/trail_list_item.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/routes/list_detail_map_screen.dart';
import 'package:wanderer/routes/list_detail_screen.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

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

class _FakeBox<T> extends Fake implements Box<T> {
  @override
  List<T> getAll() => [];
}

class _FakeStore extends Fake implements Store {
  @override
  Box<T> box<T>() => _FakeBox<T>();
}

const _me = TestActor(id: 'actor-me', preferredUsername: 'tester');
const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  domain: 'other.example',
);
const _twin = TestActor(
  id: 'actor-twin',
  preferredUsername: 'bob',
  domain: 'other.example',
);
const _ann = TestActor(id: 'actor-ann', preferredUsername: 'ann');

const _noticeText = 'This list was created by a user you blocked.';

/// Pumps for a while instead of waiting for the frames to stop: a skeleton
/// shimmer or a spinner never stops animating.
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
      ..addActor(_twin)
      ..addActor(_ann)
      ..trails.addAll(const [
        TestTrail('trail_of_bob', 'actor-bob'),
        TestTrail('trail_of_eve', 'actor-eve'),
      ])
      ..lists.addAll(const [
        TestList(
          'list_of_bob',
          'actor-bob',
          trailIds: ['trail_of_bob', 'trail_of_eve'],
        ),
        TestList('list_of_twin', 'actor-twin', trailIds: ['trail_of_eve']),
        TestList('list_of_ann', 'actor-ann', trailIds: ['trail_of_eve']),
        TestList(
          'list_of_me',
          'actor-me',
          trailIds: ['trail_of_eve', 'trail_of_bob'],
        ),
      ]);
  });

  late GoRouter router;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    String location = '/list/list_of_bob',
    Size size = const Size(800, 3000),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(
          path: '/list/:id',
          builder: (context, state) =>
              ListDetailScreen(id: state.pathParameters['id']!),
          routes: [
            GoRoute(
              path: 'map',
              builder: (context, state) => ListDetailMapScreen(
                id: state.pathParameters['id']!,
                revealedList: revealedListOf(state.extra),
              ),
            ),
          ],
        ),
        GoRoute(
          path: '/profile/:handle',
          builder: (context, state) =>
              Scaffold(body: Text('profile ${state.pathParameters['handle']}')),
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
          unitProvider.overrideWithValue('metric'),
          trailSyncProvider.overrideWith(() => _StubTrailSync()),
          mapStyleJsonProvider.overrideWith(
            (ref) => Completer<String>().future,
          ),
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
      tester.element(find.byType(Scaffold).first),
    );
    container.listen(contentRefetchProvider, (_, _) {});
    await settle(tester);
    return container;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  final menuButton = find.byWidgetPredicate((w) => w is PopupMenuButton);

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(menuButton);
    await tester.pumpAndSettle();
  }

  Finder menuItem(String label) => find.widgetWithText(ListTile, label);

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AlertDialog), matching: finder);

  Future<void> blockFromMenu(WidgetTester tester) async {
    await openMenu(tester);
    await tester.tap(menuItem('Block user'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog(find.text('Block user')));
    await settle(tester);
  }

  Finder inNotice(String text) => find.descendant(
    of: find.byType(BlockedNotice),
    matching: find.text(text),
  );

  Future<void> showAnyway(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Show anyway'));
    await tester.pump();
    await tester.tap(find.text('Show anyway'));
    await settle(tester);
  }

  Finder focusedText(String text) {
    final focused = FocusManager.instance.primaryFocus?.context;
    return find.descendant(
      of: find.byElementPredicate((e) => e == focused),
      matching: find.text(text),
    );
  }

  int markerCount(WidgetTester tester) {
    final map = tester.widget<TrailCollectionMap>(
      find.byType(TrailCollectionMap),
    );
    final layer = map.children?.whereType<ml.WidgetLayer>().firstOrNull;
    return layer?.markers.length ?? 0;
  }

  Finder rowOf(String trail) => find.descendant(
    of: find.byType(TrailListItem),
    matching: find.text(trail),
  );

  final openMapButton = find.ancestor(
    of: find.byWidgetPredicate(
      (w) =>
          w is FaIcon &&
          w.icon?.codePoint ==
              FontAwesomeIcons.upRightAndDownLeftFromCenter.codePoint,
    ),
    matching: find.byType(IconButton),
  );

  List<LoggedRequest> listRequests() =>
      server.requestsOf('GET', '/list/list_of_bob');

  group('a list of a blocked user', () {
    setUp(() => server.blockFor('user-me', 'actor-bob'));

    testWidgets('shows the notice and nothing of the list', (tester) async {
      await pump(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.text(_noticeText), findsOneWidget);
      expect(find.byType(TrailListItem), findsNothing);
      expect(find.byType(TrailCollectionMap), findsNothing);
      expect(find.text('Description'), findsNothing);
      expect(find.text('Map'), findsNothing);
      expect(find.text('list_of_bob'), findsNothing);
      await unmount(tester);
    });

    testWidgets('puts the notice, the bar and the name of the list below the '
        'status bar and the app bar', (tester) async {
      tester.view.padding = const FakeViewPadding(top: 62);
      tester.view.viewPadding = const FakeViewPadding(top: 62);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await pump(tester);

      final appBar = tester.getBottomLeft(find.byType(AppBar)).dy;
      expect(appBar, 62 + kToolbarHeight);
      expect(tester.getTopLeft(find.byType(BlockedNotice)).dy, appBar + 16);

      await showAnyway(tester);

      expect(tester.getTopLeft(find.byType(BlockedRevealBar)).dy, appBar + 16);
      expect(
        tester.getTopLeft(find.text('list_of_bob')).dy,
        greaterThan(appBar),
      );
      await unmount(tester);
    });

    testWidgets('has a menu with Report list and Unblock user only', (
      tester,
    ) async {
      await pump(tester);

      await openMenu(tester);
      expect(
        find.byWidgetPredicate((w) => w is PopupMenuItem),
        findsNWidgets(2),
      );
      expect(menuItem('Report list'), findsOneWidget);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await unmount(tester);
    });

    testWidgets('sends no request that asks for the blocked content', (
      tester,
    ) async {
      await pump(tester);

      expect(listRequests().map((r) => r.query['show_blocked']), [null]);
      await unmount(tester);
    });

    testWidgets('Unblock user shows the list with the focus on its name', (
      tester,
    ) async {
      await pump(tester);

      await tester.tap(inNotice('Unblock user'));
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('list_of_bob'), findsOneWidget);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      expect(find.text('2 Trails'), findsOneWidget);
      expect(focusedText('list_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Unblock user in the menu does the same', (tester) async {
      await pump(tester);

      await openMenu(tester);
      await tester.tap(menuItem('Unblock user'));
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      expect(focusedText('list_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('only the blocked actor gets the notice, not another with '
        'the same handle', (tester) async {
      await pump(tester, location: '/list/list_of_twin');

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('list_of_twin'), findsOneWidget);
      expect(find.text('@bob@other.example'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('Show anyway', () {
    setUp(() => server.blockFor('user-me', 'actor-bob'));

    testWidgets('requests the list with the actor id and shows its trails', (
      tester,
    ) async {
      await pump(tester);

      await showAnyway(tester);

      expect(listRequests().map((r) => r.query['show_blocked']), [
        null,
        'actor-bob',
      ]);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('list_of_bob'), findsOneWidget);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      expect(rowOf('trail_of_eve'), findsOneWidget);
      expect(find.text('2 Trails'), findsOneWidget);
      expect(find.byType(TrailCollectionMap), findsOneWidget);
      expect(markerCount(tester), 2);
      await unmount(tester);
    });

    testWidgets('puts the bar first and offers Unblock user in the menu', (
      tester,
    ) async {
      await pump(tester);
      await showAnyway(tester);

      expect(find.byType(BlockedRevealBar), findsOneWidget);
      final bar = tester.getTopLeft(find.byType(BlockedRevealBar)).dy;
      expect(bar, greaterThanOrEqualTo(kToolbarHeight));
      expect(bar, lessThan(tester.getTopLeft(find.text('list_of_bob')).dy));

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await unmount(tester);
    });

    testWidgets('the full-screen map shows the same trails', (tester) async {
      await pump(tester);
      await showAnyway(tester);
      final requests = listRequests().length;

      await tester.tap(openMapButton);
      await settle(tester);

      expect(find.byType(ListDetailMapScreen), findsOneWidget);
      expect(markerCount(tester), 2);
      expect(listRequests().length, requests);
      await unmount(tester);
    });

    testWidgets('Hide content again drops the list and keeps the notice', (
      tester,
    ) async {
      await pump(tester);
      await showAnyway(tester);

      await tester.tap(find.text('Hide content again'));
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailListItem), findsNothing);
      expect(find.byType(TrailCollectionMap), findsNothing);
      expect(focusedText('You blocked this user'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('after Hide content again an unblock shows the list as the '
        'server has it now', (tester) async {
      final container = await pump(tester);
      await showAnyway(tester);
      await tester.tap(find.text('Hide content again'));
      await settle(tester);

      server.lists[0] = const TestList(
        'list_of_bob',
        'actor-bob',
        trailIds: ['trail_of_bob', 'trail_of_eve', 'trail_of_new'],
      );
      server.trails.add(const TestTrail('trail_of_new', 'actor-eve'));
      server.unblockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(rowOf('trail_of_new'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('leaving and opening the list again starts with the notice', (
      tester,
    ) async {
      await pump(tester, location: '/list/list_of_twin');
      router.push('/list/list_of_bob');
      await settle(tester);
      await showAnyway(tester);
      expect(find.byType(BlockedRevealBar), findsOneWidget);

      router.pop();
      await settle(tester);
      router.push('/list/list_of_bob');
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.byType(BlockedNotice), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('an unblock from another device ends the reveal', (
      tester,
    ) async {
      final container = await pump(tester);
      await showAnyway(tester);
      expect(find.byType(BlockedRevealBar), findsOneWidget);

      server.unblockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('list_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a 404 shows the unavailable line without a new try', (
      tester,
    ) async {
      await pump(tester);
      server.respondWith('GET', '/list/list_of_bob', 404, {'message': 'gone'});

      await showAnyway(tester);

      expect(
        inNotice(
          'This content is no longer available. It may have been deleted, or '
          'a share from this user ended when you blocked them.',
        ),
        findsOneWidget,
      );
      expect(find.text('Show anyway'), findsNothing);
      expect(find.byType(TrailListItem), findsNothing);
      await unmount(tester);
    });

    testWidgets('a 500 shows the retry line and a new try works', (
      tester,
    ) async {
      await pump(tester);
      server.respondWith('GET', '/list/list_of_bob', 500, {'message': 'x'});

      await showAnyway(tester);
      expect(
        inNotice('The content could not be loaded. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('Show anyway'), findsOneWidget);

      server.clearOverrides();
      await showAnyway(tester);
      expect(find.byType(BlockedRevealBar), findsOneWidget);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('a revealed list on a refresh', () {
    setUp(() {
      server.blockFor('user-me', 'actor-bob');
      server.trails.add(const TestTrail('trail_of_ann', 'actor-ann'));
      server.lists[0] = const TestList(
        'list_of_bob',
        'actor-bob',
        trailIds: ['trail_of_bob', 'trail_of_ann'],
      );
    });

    void reload(ProviderContainer c) =>
        c.read(contentRefreshProvider.notifier).reload();

    testWidgets('drops the trails of a user blocked since it was revealed', (
      tester,
    ) async {
      final container = await pump(tester);
      await showAnyway(tester);
      expect(rowOf('trail_of_ann'), findsOneWidget);
      expect(find.text('2 Trails'), findsOneWidget);

      server.blockFor('user-me', 'actor-ann');
      reload(container);
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsOneWidget);
      expect(rowOf('trail_of_ann'), findsNothing);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      expect(find.text('1 Trail'), findsOneWidget);
      // The reveal and the refresh both ask for the blocked author's list.
      expect(
        listRequests().where((r) => r.query['show_blocked'] == 'actor-bob'),
        hasLength(2),
      );
      await unmount(tester);
    });

    testWidgets('drops them from its full-screen map as well', (tester) async {
      final container = await pump(tester);
      await showAnyway(tester);
      await tester.ensureVisible(openMapButton);
      await tester.tap(openMapButton);
      await settle(tester);
      expect(find.byType(ListDetailMapScreen), findsOneWidget);
      final map = find.descendant(
        of: find.byType(ListDetailMapScreen),
        matching: find.byType(TrailCollectionMap),
      );
      int markers() =>
          tester
              .widget<TrailCollectionMap>(map)
              .children
              ?.whereType<ml.WidgetLayer>()
              .firstOrNull
              ?.markers
              .length ??
          0;
      expect(markers(), 2);

      server.blockFor('user-me', 'actor-ann');
      reload(container);
      await settle(tester);

      expect(markers(), 1);
      await unmount(tester);
    });

    testWidgets('stays on screen when the request fails', (tester) async {
      final container = await pump(tester);
      await showAnyway(tester);
      server.respondWith('GET', '/list/list_of_bob', 500);

      reload(container);
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsOneWidget);
      expect(rowOf('trail_of_ann'), findsOneWidget);
      expect(find.byType(WandererError), findsNothing);
      await unmount(tester);
    });

    testWidgets('is fetched again after a refresh that came while it loaded', (
      tester,
    ) async {
      final container = await pump(tester);
      final stale = server.holdAnswer('GET', '/list/list_of_bob');
      await showAnyway(tester);
      expect(find.byType(BlockedRevealBar), findsNothing);

      server.blockFor('user-me', 'actor-ann');
      reload(container);
      await settle(tester);
      stale.complete();
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsOneWidget);
      expect(rowOf('trail_of_ann'), findsNothing);
      await unmount(tester);
    });
  });

  group('the list decides from its own record', () {
    testWidgets('a list without viewer_block shows the list', (tester) async {
      await pump(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('list_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a list with viewer_block shows the notice', (tester) async {
      server.blockFor('user-me', 'actor-bob');

      await pump(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.text('list_of_bob'), findsNothing);
      await unmount(tester);
    });

    testWidgets('the trails of the answer are all shown', (tester) async {
      await pump(tester);

      expect(rowOf('trail_of_bob'), findsOneWidget);
      expect(rowOf('trail_of_eve'), findsOneWidget);
      expect(find.text('2 Trails'), findsOneWidget);
      expect(markerCount(tester), 2);
      await unmount(tester);
    });

    testWidgets('the full-screen map shows the trails of the answer', (
      tester,
    ) async {
      await pump(tester, location: '/list/list_of_bob/map');

      expect(markerCount(tester), 2);
      await unmount(tester);
    });

    testWidgets('the menu offers Unblock user from the list and lifts the '
        'block it names', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await tester.tap(menuItem('Unblock user'));
      await settle(tester);

      expect(server.requestsOf('DELETE', '/block/').map((r) => r.path), [
        '/block/blk000000000001',
      ]);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the menu offers Block user on a list without viewer_block', (
      tester,
    ) async {
      await pump(tester);

      await openMenu(tester);
      expect(menuItem('Block user'), findsOneWidget);
      expect(menuItem('Unblock user'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a block made from the menu switches the screen before the '
        'list is read again', (tester) async {
      await pump(tester);
      final reload = server.hold('GET', '/list/list_of_bob');

      await blockFromMenu(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailListItem), findsNothing);
      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);

      reload.complete();
      await settle(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Unblock user in that menu lifts the block the action made', (
      tester,
    ) async {
      await pump(tester);
      final reload = server.hold('GET', '/list/list_of_bob');
      await blockFromMenu(tester);

      await openMenu(tester);
      await tester.tap(menuItem('Unblock user'));
      await settle(tester);

      expect(server.requestsOf('DELETE', '/block/').map((r) => r.path), [
        '/block/blk000000000001',
      ]);
      reload.complete();
      await settle(tester);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('an unblock switches the screen before the list is read '
        'again', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);
      final reload = server.hold('GET', '/list/list_of_bob');

      await tester.tap(inNotice('Unblock user'));
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Mock List Name'), findsOneWidget);
      reload.complete();
      await settle(tester);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Mock List Name'), findsNothing);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a block made here ends when a later load shows none', (
      tester,
    ) async {
      final container = await pump(tester);
      await blockFromMenu(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      server.unblockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a load that fails keeps the notice on screen', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester);
      server.respondWith('GET', '/list/list_of_bob', 500, {'message': 'x'});

      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(WandererError), findsNothing);
      await unmount(tester);
    });

    testWidgets('a load that fails keeps the list on screen', (tester) async {
      final container = await pump(tester);
      server.respondWith('GET', '/list/list_of_bob', 500, {'message': 'x'});

      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.byType(WandererError), findsNothing);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a revealed list offers Unblock user with the block of the '
        'record', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);
      await showAnyway(tester);

      await tester.tap(
        find.descendant(
          of: find.byType(BlockedRevealBar),
          matching: find.text('Unblock user'),
        ),
      );
      await settle(tester);

      expect(server.requestsOf('DELETE', '/block/').map((r) => r.path), [
        '/block/blk000000000001',
      ]);
      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('the full-screen map', () {
    testWidgets('without the reveal shows none of the blocked user\'s trails', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester, location: '/list/list_of_bob/map');

      expect(find.byType(WandererError), findsNothing);
      expect(find.byType(TrailCollectionMap), findsOneWidget);
      expect(markerCount(tester), 1);
      await unmount(tester);
    });

    testWidgets('of an ordinary list shows every trail', (tester) async {
      await pump(tester, location: '/list/list_of_bob/map');

      expect(markerCount(tester), 2);
      await unmount(tester);
    });

    testWidgets('keeps out the trails of a user blocked while it is open', (
      tester,
    ) async {
      final container = await pump(tester, location: '/list/list_of_bob/map');
      expect(markerCount(tester), 2);

      server.blockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(markerCount(tester), 1);
      await unmount(tester);
    });
  });

  group('the menu', () {
    testWidgets('Block user switches to the notice in place', (tester) async {
      final container = await pump(tester);
      expect(rowOf('trail_of_bob'), findsOneWidget);
      final location = router.state.uri.toString();

      await blockFromMenu(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailListItem), findsNothing);
      expect(router.state.uri.toString(), location);
      expect(container.read(toastProvider), isEmpty);
      expect(focusedText('You blocked this user'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('is not offered on the own list', (tester) async {
      await pump(tester, location: '/list/list_of_me');

      expect(menuButton, findsNothing);
      await unmount(tester);
    });

    testWidgets('is not offered when the list has no author record', (
      tester,
    ) async {
      server.actors.remove('actor-ann');
      await pump(tester, location: '/list/list_of_ann');

      expect(find.text('list_of_ann'), findsOneWidget);
      expect(menuButton, findsNothing);
      await unmount(tester);
    });
  });

  group('the own list', () {
    setUp(() => server.blockFor('user-me', 'actor-bob'));

    testWidgets('leaves out the trails of a blocked user', (tester) async {
      await pump(tester, location: '/list/list_of_me');

      expect(find.byType(BlockedNotice), findsNothing);
      expect(rowOf('trail_of_eve'), findsOneWidget);
      expect(rowOf('trail_of_bob'), findsNothing);
      expect(find.text('1 Trail'), findsOneWidget);
      expect(markerCount(tester), 1);
      await unmount(tester);
    });

    testWidgets('drops the trails and the totals when the block happens while '
        'it is open', (tester) async {
      server.unblockFor('user-me', 'actor-bob');
      final container = await pump(tester, location: '/list/list_of_me');
      expect(find.text('2 Trails'), findsOneWidget);
      expect(find.text('2.00 km'), findsOneWidget);
      expect(markerCount(tester), 2);

      server.blockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(rowOf('trail_of_bob'), findsNothing);
      expect(find.text('1 Trail'), findsOneWidget);
      expect(find.text('2.00 km'), findsNothing);
      // The total in the header and the chip of the one trail left.
      expect(find.text('1.00 km'), findsNWidgets(2));
      expect(markerCount(tester), 1);
      await unmount(tester);
    });
  });

  group('the author line', () {
    testWidgets('reads @name for a user without a domain and links to it', (
      tester,
    ) async {
      await pump(tester, location: '/list/list_of_ann');

      expect(find.text('@ann'), findsOneWidget);
      expect(find.textContaining('null'), findsNothing);

      await tester.tap(find.text('@ann'));
      await settle(tester);
      expect(find.text('profile @ann'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('reads @name@domain for a remote user', (tester) async {
      await pump(tester);

      expect(find.text('@bob@other.example'), findsOneWidget);
      await unmount(tester);
    });
  });
}
