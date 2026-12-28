// The trail detail screen with the real providers and the
// real library provider over an in-memory store. Only the signed-in user and
// the server are replaced.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:objectbox/objectbox.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/moderation/blocked_reveal_bar.dart';
import 'package:wanderer/components/trail/comment_list.dart';
import 'package:wanderer/components/trail/like_button.dart';
import 'package:wanderer/components/trail/summit_log_list.dart';
import 'package:wanderer/components/trail/trail_panel.dart';
import 'package:wanderer/entities/active_navigation_entity.dart';
import 'package:wanderer/entities/trail_entity.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/local_trail_provider.dart';
import 'package:wanderer/provider/trail/comment_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/routes/trail_detail_screen.dart';
import 'package:wanderer/store/active_navigation_store.dart' as session;
import 'package:wanderer/theme/theme.dart';

import '../provider/moderation/moderation_test_server.dart';
import '../real_text.dart';

UserEntity _user(String id) => UserEntity(
  id: id,
  collectionId: 'users',
  collectionName: 'users',
  actorId: id == 'user-me' ? 'actor-me' : 'actor-$id',
  username: 'tester',
  preferredUsername: 'tester',
  email: 'tester@example.com',
  iri: 'https://example.test/u/tester',
  serverUrl: 'https://example.test',
  created: DateTime(2024),
  updated: DateTime(2024),
);

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => _user('user-me');

  void switchTo(String id) => state = AsyncData(_user(id));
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

/// What the trail provider answers from the device when the server cannot be
/// reached.
class _StoredTrail extends TrailNotifier {
  _StoredTrail(this._trail);

  final Trail _trail;

  @override
  FutureOr<Trail> build(String id) => _trail;
}

class _FakeQuery<T> extends Fake implements Query<T> {
  _FakeQuery(this._rows);

  final List<T> _rows;

  @override
  List<T> find() => List.of(_rows);

  @override
  T? findFirst() => _rows.firstOrNull;

  @override
  int count() => _rows.length;

  @override
  void close() {}
}

class _FakeQueryBuilder<T> extends Fake implements QueryBuilder<T> {
  _FakeQueryBuilder(this._rows);

  final List<T> _rows;

  @override
  Query<T> build() => _FakeQuery<T>(_rows);
}

/// A box over a list. Queries return every row, so a test that needs a
/// library holds the one trail it opens.
class _FakeBox<T> extends Fake implements Box<T> {
  _FakeBox(this._rows, this._writes);

  final List<T> _rows;
  final List<String> _writes;

  @override
  List<T> getAll() => List.of(_rows);

  @override
  QueryBuilder<T> query([Condition<T>? qc]) => _FakeQueryBuilder<T>(_rows);

  @override
  int put(T object, {PutMode mode = PutMode.put}) {
    _writes.add('put $T');
    return 1;
  }

  @override
  List<int> putMany(List<T> objects, {PutMode mode = PutMode.put}) {
    _writes.add('putMany $T');
    return const [];
  }

  @override
  bool remove(int id) {
    _writes.add('remove $T');
    return true;
  }

  @override
  int removeMany(List<int> ids) {
    _writes.add('removeMany $T');
    return 0;
  }

  @override
  int removeAll() {
    _writes.add('removeAll $T');
    return 0;
  }
}

/// An in-memory store that records every write.
class _FakeStore extends Fake implements Store {
  final List<String> writes = [];
  final Map<Type, Object> _rows = {};

  List<T> rows<T>() => (_rows[T] ??= <T>[]) as List<T>;

  @override
  Box<T> box<T>() => _FakeBox<T>(rows<T>(), writes);
}

const _me = TestActor(id: 'actor-me', preferredUsername: 'tester');
const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  domain: 'other.example',
  username: 'Bob',
);
const _twin = TestActor(
  id: 'actor-twin',
  preferredUsername: 'bob',
  domain: 'other.example',
  username: 'Bob',
);
const _eve = TestActor(id: 'actor-eve', preferredUsername: 'eve');

const _noticeText = 'This trail was created by a user you blocked.';

/// Pumps for a while instead of waiting for the frames to stop: a skeleton
/// shimmer or a spinner never stops animating.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late ModerationTestServer server;
  late _FakeStore store;

  setUp(() {
    store = _FakeStore();
    store.rows<UserEntity>().add(
      UserEntity(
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
      ),
    );
    server = ModerationTestServer()
      ..addActor(_me)
      ..addActor(_bob)
      ..addActor(_twin)
      ..addActor(_eve)
      ..comments.addAll(const [
        TestComment('c_bob', 'trail_of_bob', 'actor-bob', 'Comment by bob'),
        TestComment('c_eve', 'trail_of_bob', 'actor-eve', 'Comment by eve'),
        TestComment('c_twin', 'trail_of_bob', 'actor-twin', 'Comment by twin'),
      ])
      ..summitLogs.addAll(const [
        TestSummitLog('s_bob', 'trail_of_bob', 'actor-bob', text: 'Log by bob'),
        TestSummitLog('s_eve', 'trail_of_bob', 'actor-eve', text: 'Log by eve'),
        TestSummitLog(
          's_twin',
          'trail_of_bob',
          'actor-twin',
          text: 'Log by twin',
        ),
      ])
      ..trails.addAll(const [
        TestTrail('trail_of_bob', 'actor-bob'),
        TestTrail('trail_of_twin', 'actor-twin'),
        TestTrail('trail_of_eve', 'actor-eve'),
        TestTrail('trail_of_me', 'actor-me'),
        TestTrail('trail_without_author', ''),
      ]);
  });

  late GoRouter router;

  /// A copy of the trail on this device, in the library of the account.
  TrailEntity downloaded(String id) {
    final record = server.trails.firstWhere((t) => t.id == id);
    final trail = Trail.fromJson({
      ...record.toRecord(),
      'expand': {'author': server.actors[record.author]?.toJson()},
    });
    return TrailEntity.fromModel(trail)..savedByUserIds = ['user-me'];
  }

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    String location = '/trail/trail_of_bob',
    Size size = const Size(800, 3000),
    double textScale = 1.0,
    ThemeData? theme,
    List<Override> overrides = const [],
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
    router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(
          path: '/trail/:id',
          builder: (context, state) =>
              TrailDetailScreen(id: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/trail/local/:localId',
          builder: (context, state) => TrailDetailScreen(
            id: '',
            localId: state.pathParameters['localId'],
          ),
        ),
        GoRoute(
          path: '/profile/:handle',
          builder: (context, state) =>
              Scaffold(body: Text('profile ${state.pathParameters['handle']}')),
        ),
        // Stands in for the report form after a block was made from it.
        GoRoute(
          path: '/report',
          builder: (context, state) => Scaffold(
            body: TextButton(
              onPressed: () => context.pop(
                const ViewerBlock(id: 'blk000000000001', created: ''),
              ),
              child: const Text('blocked from the report'),
            ),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        retry: retry ?? (_, _) => null,
        overrides: [
          ...overrides,
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_StubAuth.new),
          objectBoxProvider.overrideWithValue(store),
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

  Future<void> closeMenu(WidgetTester tester) async {
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
  }

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AlertDialog), matching: finder);

  Future<void> blockFromMenu(WidgetTester tester) async {
    await openMenu(tester);
    await tester.tap(menuItem('Block user'));
    await tester.pumpAndSettle();
    await tester.tap(inDialog(find.text('Block user')));
    await settle(tester);
  }

  Future<void> showAnywayFromNotice(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Show anyway'));
    await tester.pump();
    await tester.tap(find.text('Show anyway'));
    await settle(tester);
  }

  Finder inNotice(String text) => find.descendant(
    of: find.byType(BlockedNotice),
    matching: find.text(text),
  );

  Finder focusedText(String text) {
    final focused = FocusManager.instance.primaryFocus?.context;
    return find.descendant(
      of: find.byElementPredicate((e) => e == focused),
      matching: find.text(text),
    );
  }

  List<LoggedRequest> trailRequests(String id) => [
    for (final r in server.requests)
      if (r.method == 'GET' && r.path == '/trail/$id') r,
  ];

  List<String> toasts(ProviderContainer c) => [
    for (final t in c.read(toastProvider)) t.text,
  ];

  final bottomBar = find.widgetWithText(ElevatedButton, 'Navigate');
  final menuLabels = [
    'Show on map',
    'Directions',
    'Download',
    'Remove',
    'Edit',
    'Delete',
    'Block user',
  ];

  group('a trail of a blocked user that is not downloaded', () {
    setUp(() => server.blockFor('user-me', 'actor-bob'));

    testWidgets('shows the notice and nothing of the trail', (tester) async {
      await pump(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.text(_noticeText), findsOneWidget);
      expect(find.text('@bob@other.example'), findsOneWidget);
      expect(find.byType(LikeButton), findsNothing);
      expect(find.byType(TrailPanel), findsNothing);
      expect(bottomBar, findsNothing);
      expect(find.text('Download'), findsNothing);
      expect(find.text('trail_of_bob'), findsNothing);
      await unmount(tester);
    });

    testWidgets('has a menu with Unblock user and none of the trail actions', (
      tester,
    ) async {
      await pump(tester);

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      for (final label in menuLabels) {
        expect(menuItem(label), findsNothing, reason: label);
      }
      expect(find.byType(PopupMenuDivider), findsNothing);
      await unmount(tester);
    });

    testWidgets('asks for the trail once and for nothing blocked', (
      tester,
    ) async {
      await pump(tester);

      expect(
        trailRequests('trail_of_bob').map((r) => r.query['show_blocked']),
        [null],
      );
      await unmount(tester);
    });

    testWidgets('is decided from the trail', (tester) async {
      await pump(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.text('trail_of_bob'), findsNothing);
      await unmount(tester);
    });

    testWidgets('Unblock user loads the trail again and focuses its name', (
      tester,
    ) async {
      await pump(tester);

      await tester.tap(inNotice('Unblock user'));
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      expect(bottomBar, findsOneWidget);
      expect(trailRequests('trail_of_bob').length, 2);
      expect(focusedText('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Unblock user in the menu does the same', (tester) async {
      await pump(tester);

      await openMenu(tester);
      await tester.tap(menuItem('Unblock user'));
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(trailRequests('trail_of_bob').length, 2);
      expect(focusedText('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('an unblock found on another device shows the trail', (
      tester,
    ) async {
      final container = await pump(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      server.unblockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(trailRequests('trail_of_bob').length, 2);
      await unmount(tester);
    });

    testWidgets('only the blocked actor gets the notice, not another with '
        'the same handle', (tester) async {
      await pump(tester, location: '/trail/trail_of_twin');

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_twin'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a download that ends turns the notice into the trail', (
      tester,
    ) async {
      final container = await pump(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
      container.invalidate(trailLibraryProvider);
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      await unmount(tester);
    });
  });

  group('a trail without a block of the viewer', () {
    testWidgets('shows the trail whose record carries no block', (
      tester,
    ) async {
      await pump(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      await openMenu(tester);
      expect(menuItem('Block user'), findsOneWidget);
      expect(menuItem('Unblock user'), findsNothing);
      await unmount(tester);
    });
  });

  group('blocking from the menu', () {
    testWidgets('a trail that is not downloaded turns into the notice', (
      tester,
    ) async {
      final container = await pump(tester);
      final location = router.state.uri.toString();
      await openMenu(tester);
      expect(menuItem('Block user'), findsOneWidget);
      await closeMenu(tester);

      await blockFromMenu(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(LikeButton), findsNothing);
      expect(bottomBar, findsNothing);
      expect(router.state.uri.toString(), location);
      expect(toasts(container), isEmpty);
      expect(focusedText('You blocked this user'), findsOneWidget);
      expect(trailRequests('trail_of_bob').length, 2);
      await unmount(tester);
    });

    testWidgets('shows the notice from the block even when the trail cannot be '
        'asked for again', (tester) async {
      await pump(tester);
      server.respondWith('GET', '/trail/trail_of_bob', 500);

      await blockFromMenu(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailPanel), findsNothing);
      expect(trailRequests('trail_of_bob').length, 2);
      await unmount(tester);
    });

    testWidgets('a trail on this device stays and says so with a toast', (
      tester,
    ) async {
      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
      final container = await pump(tester);
      expect(find.text('trail_of_bob'), findsOneWidget);

      await blockFromMenu(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      expect(bottomBar, findsOneWidget);
      expect(toasts(container), [
        'Blocked @bob@other.example. You no longer see their content.',
      ]);
      // The block's refresh signal loads the trail once more.
      expect(trailRequests('trail_of_bob').length, 2);
      await unmount(tester);
    });

    testWidgets('the menu of the notice unblocks the block it made', (
      tester,
    ) async {
      await pump(tester);
      await blockFromMenu(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await tester.tap(menuItem('Unblock user'));
      await settle(tester);

      expect(server.blockedBy('user-me'), isEmpty);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(focusedText('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Unblock user in the notice ends the block it made', (
      tester,
    ) async {
      await pump(tester);
      await blockFromMenu(tester);

      await tester.tap(inNotice('Unblock user'));
      await settle(tester);

      expect(server.blockedBy('user-me'), isEmpty);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the block made on the screen gives way to the record', (
      tester,
    ) async {
      final container = await pump(tester);
      await blockFromMenu(tester);

      container.invalidate(trailProvider('trail_of_bob'));
      await settle(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      server.unblockFor('user-me', 'actor-bob');
      container.invalidate(trailProvider('trail_of_bob'));
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the block made on the screen covers only that trail', (
      tester,
    ) async {
      await pump(tester);
      await blockFromMenu(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      router.go('/trail/trail_of_eve');
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_eve'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a trail on this device offers Unblock user from the block it '
        'made and keeps its content', (tester) async {
      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
      final container = await pump(tester);
      await blockFromMenu(tester);

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      await tester.tap(menuItem('Unblock user'));
      await settle(tester);

      expect(server.blockedBy('user-me'), isEmpty);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(toasts(container), hasLength(2));
      await openMenu(tester);
      expect(menuItem('Block user'), findsOneWidget);
      await closeMenu(tester);
      await unmount(tester);
    });

    testWidgets('is not offered on the own trail', (tester) async {
      await pump(tester, location: '/trail/trail_of_me');

      await openMenu(tester);
      expect(menuItem('Block user'), findsNothing);
      expect(menuItem('Unblock user'), findsNothing);
      await unmount(tester);
    });

    testWidgets('is not offered when the trail has no author record', (
      tester,
    ) async {
      server.actors.remove('actor-eve');
      await pump(tester, location: '/trail/trail_of_eve');

      expect(find.text('trail_of_eve'), findsOneWidget);
      await openMenu(tester);
      expect(menuItem('Block user'), findsNothing);
      await unmount(tester);
    });

    testWidgets('offline shows the offline toast and opens nothing', (
      tester,
    ) async {
      final container = await pump(tester);
      container.read(onlineStatusProvider.notifier).markOffline();

      await openMenu(tester);
      await tester.tap(menuItem('Block user'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(toasts(container), hasLength(1));
      expect(find.byType(BlockedNotice), findsNothing);
      expect(server.requestsOf('PUT', '/block'), isEmpty);
      await unmount(tester);
    });
  });

  group('a trail on this device', () {
    setUp(() {
      server.blockFor('user-me', 'actor-bob');
      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
    });

    testWidgets('shows at once and offers Unblock user in the full menu', (
      tester,
    ) async {
      final container = await pump(tester);

      expect(
        container.read(trailProvider('trail_of_bob')).value?.viewerBlock,
        isNotNull,
      );
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      expect(bottomBar, findsOneWidget);

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      expect(menuItem('Show on map'), findsOneWidget);
      expect(menuItem('Remove'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('shows from the stored copy while offline', (tester) async {
      final stored = downloaded('trail_of_bob').toModel();
      final container = await pump(
        tester,
        overrides: [
          trailProvider('trail_of_bob')
              .overrideWith(() => _StoredTrail(stored)),
        ],
      );
      container.read(onlineStatusProvider.notifier).markOffline();
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(bottomBar, findsOneWidget);
      await unmount(tester);
    });

    testWidgets('stays in the library, and a running session goes on, when '
        'its author is blocked from it', (tester) async {
      server.unblockFor('user-me', 'actor-bob');
      final entity = ActiveNavigationEntity(
        trailId: 'trail_of_bob',
        currentManeuverIndex: 3,
        updatedAtUtc: DateTime.utc(2026, 12, 1),
      );
      store.rows<ActiveNavigationEntity>().add(entity);
      final container = await pump(tester);
      expect(container.read(trailLibraryProvider).map((t) => t.id), [
        'trail_of_bob',
      ]);

      await blockFromMenu(tester);

      expect(toasts(container), hasLength(1));
      expect(container.read(trailLibraryProvider).map((t) => t.id), [
        'trail_of_bob',
      ]);
      expect(session.read(store), same(entity));
      expect(entity.trailId, 'trail_of_bob');
      expect(entity.currentManeuverIndex, 3);
      expect(store.writes, isEmpty);
      expect(find.text('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('trails the notice never covers', () {
    testWidgets('an unsynced recording opened by its local id', (tester) async {
      server.blockFor('user-me', 'actor-me');
      server.blockFor('user-me', 'actor-bob');
      final recording = Trail.empty().copyWith(
        id: '',
        localId: 'local-1-0',
        author: 'actor-me',
        name: 'My recording',
        syncState: TrailSyncState.pending,
        lat: 1,
        lon: 1,
      );
      tester.view.physicalSize = const Size(800, 3000);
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
            objectBoxProvider.overrideWithValue(store),
            unitProvider.overrideWithValue('metric'),
            trailSyncProvider.overrideWith(() => _StubTrailSync()),
            localTrailProvider('local-1-0').overrideWithValue(recording),
            ownLiveCaptureProvider('local-1-0').overrideWithValue(true),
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
            home: const TrailDetailScreen(id: '', localId: 'local-1-0'),
          ),
        ),
      );
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('My recording'), findsOneWidget);
      await openMenu(tester);
      expect(menuItem('Block user'), findsNothing);
      expect(menuItem('Unblock user'), findsNothing);
      expect(server.requestsOf('GET', '/trail/'), isEmpty);
      await unmount(tester);
    });

    testWidgets('the own trail, whatever the server says', (tester) async {
      server.blockFor('user-me', 'actor-me');
      await pump(tester, location: '/trail/trail_of_me');

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_me'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a trail without an author id', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester, location: '/trail/trail_without_author');

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_without_author'), findsOneWidget);
      await openMenu(tester);
      expect(menuItem('Block user'), findsNothing);
      await unmount(tester);
    });
  });

  group('Show anyway', () {
    setUp(() => server.blockFor('user-me', 'actor-bob'));

    Future<void> showAnyway(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Show anyway'));
      await tester.pump();
      await tester.tap(find.text('Show anyway'));
      await settle(tester);
    }

    Future<void> openTab(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await settle(tester);
    }

    List<LoggedRequest> commentRequests() =>
        server.requestsOf('GET', '/trail/trail_of_bob/comment');

    testWidgets('asks for the trail once more with the actor id and shows it', (
      tester,
    ) async {
      await pump(tester);

      await showAnyway(tester);

      expect(
        trailRequests('trail_of_bob').map((r) => r.query['show_blocked']),
        [null, 'actor-bob'],
      );
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.byType(BlockedRevealBar), findsOneWidget);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      expect(bottomBar, findsOneWidget);
      expect(find.text('Download'), findsWidgets);
      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await unmount(tester);
    });

    testWidgets('puts the notice and the bar below the status bar and the app '
        'bar', (tester) async {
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
      await unmount(tester);
    });

    testWidgets('puts the bar below the app bar and above the trail', (
      tester,
    ) async {
      await pump(tester);
      await showAnyway(tester);

      final bar = tester.getTopLeft(find.byType(BlockedRevealBar)).dy;
      expect(bar, greaterThanOrEqualTo(kToolbarHeight));
      expect(bar, lessThan(tester.getTopLeft(find.text('trail_of_bob')).dy));
      await unmount(tester);
    });

    testWidgets('lists the comments of that user and no other blocked user', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-eve');
      await pump(tester);
      await showAnyway(tester);

      await openTab(tester, 'Comments');

      expect(commentRequests().map((r) => r.query['show_blocked']), [
        'actor-bob',
      ]);
      expect(find.text('Comment by bob'), findsOneWidget);
      expect(find.text('Comment by twin'), findsOneWidget);
      expect(find.text('Comment by eve'), findsNothing);
      await unmount(tester);
    });

    testWidgets('drops the comments of a user blocked while they are listed', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester);
      await showAnyway(tester);
      await openTab(tester, 'Comments');
      expect(find.text('Comment by bob'), findsOneWidget);
      expect(find.text('Comment by eve'), findsOneWidget);

      server.blockFor('user-me', 'actor-eve');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('Comment by eve'), findsNothing);
      expect(find.text('Comment by bob'), findsOneWidget);
      expect(find.text('Comment by twin'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('lists no summit logs of either blocked user', (tester) async {
      server.blockFor('user-me', 'actor-eve');
      await pump(tester);
      await showAnyway(tester);

      await openTab(tester, 'Summit Book');

      expect(find.text('Log by twin'), findsOneWidget);
      expect(find.text('Log by bob'), findsNothing);
      expect(find.text('Log by eve'), findsNothing);
      expect(
        server
            .requestsOf('GET', '/summit-log')
            .map((r) => r.query['show_blocked']),
        everyElement(isNull),
      );
      await unmount(tester);
    });

    testWidgets('a 404 shows the unavailable line without a new try', (
      tester,
    ) async {
      await pump(tester);
      server.respondWith('GET', '/trail/trail_of_bob', 404, {'message': 'x'});

      await showAnyway(tester);

      expect(
        inNotice(
          'This content is no longer available. It may have been deleted, or '
          'a share from this user ended when you blocked them.',
        ),
        findsOneWidget,
      );
      expect(find.text('Show anyway'), findsNothing);
      expect(find.byType(BlockedRevealBar), findsNothing);
      await unmount(tester);
    });

    testWidgets('a 403 does the same', (tester) async {
      await pump(tester);
      server.respondWith('GET', '/trail/trail_of_bob', 403, {'message': 'x'});

      await showAnyway(tester);

      expect(find.text('Show anyway'), findsNothing);
      expect(find.byType(BlockedNotice), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a 500 shows the retry line and a new try works', (
      tester,
    ) async {
      await pump(tester);
      server.respondWith('GET', '/trail/trail_of_bob', 500, {'message': 'x'});

      await showAnyway(tester);
      expect(
        inNotice('The content could not be loaded. Please try again.'),
        findsOneWidget,
      );
      expect(find.text('Show anyway'), findsOneWidget);
      expect(focusedText('Show anyway'), findsOneWidget);

      server.clearOverrides();
      await showAnyway(tester);
      expect(find.byType(BlockedRevealBar), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Hide content again shows the notice with the focus on it', (
      tester,
    ) async {
      await pump(tester);
      await showAnyway(tester);

      await tester.tap(find.text('Hide content again'));
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailPanel), findsNothing);
      expect(focusedText('You blocked this user'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('opening the trail again starts with the notice', (
      tester,
    ) async {
      await pump(tester, location: '/trail/trail_of_twin');
      router.push('/trail/trail_of_bob');
      await settle(tester);
      await showAnyway(tester);
      expect(find.byType(BlockedRevealBar), findsOneWidget);

      router.pop();
      await settle(tester);
      router.push('/trail/trail_of_bob');
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.byType(BlockedNotice), findsOneWidget);
      await unmount(tester);
    });

    testWidgets(
      'Unblock user on the bar shows the trail and focuses its name',
      (tester) async {
        await pump(tester);
        await showAnyway(tester);

        await tester.tap(find.text('Unblock user').first);
        await settle(tester);

        expect(find.byType(BlockedRevealBar), findsNothing);
        expect(find.byType(BlockedNotice), findsNothing);
        expect(find.text('trail_of_bob'), findsOneWidget);
        expect(focusedText('trail_of_bob'), findsOneWidget);
        await unmount(tester);
      },
    );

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
      expect(find.text('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a like on the revealed trail updates its count', (
      tester,
    ) async {
      await pump(tester);
      await showAnyway(tester);

      await tester.tap(find.byType(LikeButton));
      await settle(tester);

      expect(
        find.descendant(of: find.byType(LikeButton), matching: find.text('1')),
        findsOneWidget,
      );
      await unmount(tester);
    });
  });

  group('the refresh signal', () {
    void reload(ProviderContainer c) =>
        c.read(contentRefreshProvider.notifier).reload();

    testWidgets('loads the trail again and keeps showing it meanwhile', (
      tester,
    ) async {
      final container = await pump(tester, location: '/trail/trail_of_eve');
      expect(find.text('trail_of_eve'), findsOneWidget);
      final answer = server.hold('GET', '/trail/trail_of_eve');

      reload(container);
      await settle(tester);

      expect(trailRequests('trail_of_eve').length, 2);
      expect(find.text('trail_of_eve'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      answer.complete();
      await settle(tester);
      expect(find.text('trail_of_eve'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a signal while the trail loads asks again', (tester) async {
      final container = await pump(tester, location: '/trail/trail_of_eve');
      final answer = server.hold('GET', '/trail/trail_of_eve');

      reload(container);
      await settle(tester);
      reload(container);
      await settle(tester);

      expect(trailRequests('trail_of_eve').length, 3);
      answer.complete();
      await settle(tester);
      expect(find.text('trail_of_eve'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a late answer from before an unblock does not bring the '
        'notice back', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester);
      final stale = server.holdAnswer('GET', '/trail/trail_of_bob');
      reload(container);
      await settle(tester);

      // Unblocked elsewhere while that reload is still on its way; the hold
      // only applies to the request already sent.
      server.releaseNewRequests();
      server.unblockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);
      stale.complete();
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a trail on this device is loaded again and never turns into '
        'the notice', (tester) async {
      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
      final container = await pump(tester);

      server.blockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);

      expect(trailRequests('trail_of_bob').length, 2);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await closeMenu(tester);
      await unmount(tester);
    });

    testWidgets('Unblock user of a block the record names leaves Block user in '
        'the menu of a trail on this device', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
      await pump(tester);

      await openMenu(tester);
      await tester.tap(menuItem('Unblock user'));
      await settle(tester);

      expect(server.blockedBy('user-me'), isEmpty);
      await openMenu(tester);
      expect(menuItem('Block user'), findsOneWidget);
      expect(menuItem('Unblock user'), findsNothing);
      await closeMenu(tester);
      await unmount(tester);
    });

    testWidgets('an unblock whose reload fails shows the trail and offers '
        'Block user', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);
      server.respondWith('GET', '/trail/trail_of_bob', 500);

      await tester.tap(inNotice('Unblock user'));
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      await openMenu(tester);
      expect(menuItem('Block user'), findsOneWidget);
      expect(menuItem('Unblock user'), findsNothing);
      await closeMenu(tester);
      await unmount(tester);
    });

    testWidgets('the menu drops a block it made once the notice lifted it', (
      tester,
    ) async {
      await pump(tester);
      server.respondWith('GET', '/trail/trail_of_bob', 500);
      await blockFromMenu(tester);

      await tester.tap(inNotice('Unblock user'));
      await settle(tester);

      expect(server.blockedBy('user-me'), isEmpty);
      await openMenu(tester);
      expect(menuItem('Block user'), findsOneWidget);
      expect(menuItem('Unblock user'), findsNothing);
      await closeMenu(tester);
      await unmount(tester);
    });

    testWidgets('a reload that fails keeps the trail on screen', (
      tester,
    ) async {
      final container = await pump(tester, location: '/trail/trail_of_eve');
      server.respondWith('GET', '/trail/trail_of_eve', 500);

      reload(container);
      await settle(tester);

      expect(trailRequests('trail_of_eve').length, 2);
      expect(find.text('trail_of_eve'), findsOneWidget);
      expect(find.byType(LikeButton), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a block made on another device turns the trail into the '
        'notice', (tester) async {
      final container = await pump(tester);
      expect(find.text('trail_of_bob'), findsOneWidget);

      server.blockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.text('trail_of_bob'), findsNothing);
      await unmount(tester);
    });

    testWidgets('an unblock on another device ends the notice of a block made '
        'here', (tester) async {
      final container = await pump(tester);
      server.respondWith('GET', '/trail/trail_of_bob', 500);
      await blockFromMenu(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      server.clearOverrides();
      server.unblockFor('user-me', 'actor-bob');
      reload(container);
      await settle(tester);

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('an answer that was worked out before a block made here '
        'does not end its notice', (tester) async {
      final container = await pump(tester);
      final stale = server.holdAnswer('GET', '/trail/trail_of_bob');
      reload(container);
      await settle(tester);

      await blockFromMenu(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);
      stale.complete();
      await settle(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.text('trail_of_bob'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a block made here stays while the answer still carries it', (
      tester,
    ) async {
      final container = await pump(tester);
      await blockFromMenu(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      reload(container);
      await settle(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Unblock user in the notice deletes the block of the record', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      await tester.tap(inNotice('Unblock user'));
      await settle(tester);

      final deleted = server.requestsOf('DELETE', '/block/');
      expect(deleted.map((r) => r.path), ['/block/blk000000000001']);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('Unblock user on the reveal bar deletes the block of the '
        'record', (tester) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);
      await showAnywayFromNotice(tester);
      expect(find.byType(BlockedRevealBar), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(BlockedRevealBar),
          matching: find.text('Unblock user'),
        ),
      );
      await settle(tester);

      final deleted = server.requestsOf('DELETE', '/block/');
      expect(deleted.map((r) => r.path), ['/block/blk000000000001']);
      expect(find.byType(BlockedRevealBar), findsNothing);
      await unmount(tester);
    });

    testWidgets('the reveal ends when the signed-in account changes', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      final container = await pump(tester);
      await showAnywayFromNotice(tester);
      expect(find.byType(BlockedRevealBar), findsOneWidget);

      (container.read(authProvider.notifier) as _StubAuth).switchTo(
        'user-other',
      );
      await settle(tester);

      expect(find.byType(BlockedRevealBar), findsNothing);
      await unmount(tester);
    });
  });

  group('a reload of the rows that fails', () {
    // Two retries, as the app allows.
    Duration? retry(int count, Object error) =>
        count >= 2 ? null : Duration(milliseconds: 400 * (1 << count));

    for (final (label, path, row) in [
      ('Comments', '/trail/trail_of_bob/comment', 'Comment by eve'),
      ('Summit Book', '/summit-log', 'Log by eve'),
    ]) {
      testWidgets('keeps the rows under $label, during the retries and after', (
        tester,
      ) async {
        final container = await pump(tester, retry: retry);
        await tester.tap(find.text(label));
        await settle(tester);
        expect(find.text(row), findsOneWidget);
        final before = server.requestsOf('GET', path).length;
        server.respondWith('GET', path, 500);

        container.read(contentRefreshProvider.notifier).reload();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));

        expect(find.text(row), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        await tester.pump(const Duration(seconds: 2));
        await settle(tester);

        expect(server.requestsOf('GET', path).length, before + 3);
        expect(find.text(row), findsOneWidget);
        expect(find.byType(WandererError), findsNothing);
        await unmount(tester);
      });
    }
  });

  group('blocking from a comment', () {
    /// Blocks the author of a comment. [beforeConfirm] runs once the dialog is
    /// open, so a test can hold back or fail the reload the block starts.
    Future<void> blockFromComment(
      WidgetTester tester,
      String handle, {
      void Function()? beforeConfirm,
    }) async {
      await tester.tap(find.text('Comments'));
      await settle(tester);
      await tester.tap(
        find
            .byWidgetPredicate(
              (w) =>
                  w is IconButton &&
                  w.tooltip == 'Actions for the comment by $handle',
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(menuItem('Block user'));
      await tester.pumpAndSettle();
      beforeConfirm?.call();
      await tester.tap(inDialog(find.text('Block user')));
      await settle(tester);
    }

    testWidgets('the author of the trail turns the screen into the notice', (
      tester,
    ) async {
      final container = await pump(tester);

      await blockFromComment(tester, '@bob@other.example');

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailPanel), findsNothing);
      expect(toasts(container), isEmpty);
      expect(focusedText('You blocked this user'), findsOneWidget);
      // The title itself has focus, not a scope around the whole screen.
      expect(
        find.descendant(
          of: find.byElementPredicate(
            (e) => e == FocusManager.instance.primaryFocus?.context,
          ),
          matching: find.byType(Text),
        ),
        findsOneWidget,
      );
      await unmount(tester);
    });

    testWidgets('the author of the trail does so while the reload is held', (
      tester,
    ) async {
      await pump(tester);
      late Completer<void> reload;

      await blockFromComment(
        tester,
        '@bob@other.example',
        beforeConfirm: () => reload = server.hold('GET', '/trail/trail_of_bob'),
      );

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailPanel), findsNothing);
      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);
      reload.complete();
      await settle(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the author of the trail does so when the reload fails', (
      tester,
    ) async {
      await pump(tester);

      await blockFromComment(
        tester,
        '@bob@other.example',
        beforeConfirm: () => server.respondWith(
          'GET',
          '/trail/trail_of_bob',
          500,
          {'message': 'x'},
        ),
      );

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailPanel), findsNothing);
      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(menuItem('Block user'), findsNothing);
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);
      await unmount(tester);
    });

    testWidgets('a block from the report of the trail turns the screen into '
        'the notice without a reload', (tester) async {
      await pump(tester);

      await openMenu(tester);
      await tester.tap(menuItem('Report trail'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('blocked from the report'));
      await settle(tester);

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(TrailPanel), findsNothing);
      expect(focusedText('You blocked this user'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the author of a trail on this device leaves the screen as it '
        'is and shows a toast', (tester) async {
      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
      final container = await pump(tester);

      await blockFromComment(tester, '@bob@other.example');

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      expect(find.text('Comment by bob'), findsNothing);
      expect(toasts(container), [
        'Blocked @bob@other.example. You no longer see their content.',
      ]);
      await unmount(tester);
    });

    testWidgets('the last comment moves focus to the tab bar', (tester) async {
      server.comments.removeWhere(
        (c) => c.trailId == 'trail_of_bob' && c.author != 'actor-eve',
      );
      await pump(tester);

      await blockFromComment(tester, '@eve');

      expect(find.text('No comments so far'), findsOneWidget);
      final focused = find.byElementPredicate(
        (e) => e == FocusManager.instance.primaryFocus?.context,
      );
      expect(
        find.descendant(of: focused, matching: find.byType(TabBar)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: focused, matching: find.byType(TrailPanel)),
        findsNothing,
      );
      await unmount(tester);
    });

    testWidgets('another user removes their comments and keeps the trail', (
      tester,
    ) async {
      final container = await pump(tester);

      await blockFromComment(tester, '@eve');

      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('Comment by eve'), findsNothing);
      expect(find.text('Comment by bob'), findsOneWidget);
      expect(toasts(container), hasLength(1));
      await unmount(tester);
    });
  });

  group('the author blocked on the screen', () {
    Future<void> openTab(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await settle(tester);
    }

    Future<void> openRowMenu(WidgetTester tester, String label) async {
      await tester.tap(
        find
            .byWidgetPredicate((w) => w is IconButton && w.tooltip == label)
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(menuItem('Block user'));
      await tester.pumpAndSettle();
    }

    Future<void> confirm(WidgetTester tester) async {
      await tester.tap(inDialog(find.text('Block user')));
      await settle(tester);
    }

    const commentsPath = '/trail/trail_of_bob/comment';

    /// Blocks @eve from a comment. [beforeConfirm] runs once the dialog is
    /// open, so a test can hold back or fail the reload the block starts.
    Future<void> blockEveComment(
      WidgetTester tester, {
      void Function()? beforeConfirm,
    }) async {
      await openTab(tester, 'Comments');
      await openRowMenu(tester, 'Actions for the comment by @eve');
      beforeConfirm?.call();
      await confirm(tester);
    }

    String? hiddenInComments(WidgetTester tester) =>
        tester.widget<CommentList>(find.byType(CommentList)).hiddenAuthorId;

    String? hiddenInLogs(WidgetTester tester) =>
        tester.widget<SummitLogList>(find.byType(SummitLogList)).hiddenAuthorId;

    testWidgets('a block from a comment hands that author to the comments', (
      tester,
    ) async {
      await pump(tester);
      late Completer<void> reload;

      await blockEveComment(
        tester,
        beforeConfirm: () => reload = server.hold('GET', commentsPath),
      );

      expect(hiddenInComments(tester), 'actor-eve');
      reload.complete();
      await settle(tester);
      await unmount(tester);
    });

    testWidgets('a block from a summit log hands that author to the logs', (
      tester,
    ) async {
      await pump(tester);
      await openTab(tester, 'Summit Book');

      await openRowMenu(tester, 'Actions for the summit log by @eve');
      final reload = server.hold('GET', '/summit-log');
      await confirm(tester);

      expect(hiddenInLogs(tester), 'actor-eve');
      reload.complete();
      await settle(tester);
      await unmount(tester);
    });

    testWidgets('a dialog that is dismissed hands nothing', (tester) async {
      await pump(tester);
      await openTab(tester, 'Comments');
      await openRowMenu(tester, 'Actions for the comment by @eve');

      await tester.tap(inDialog(find.text("Don't block user")));
      await settle(tester);

      expect(hiddenInComments(tester), isNull);
      expect(server.requestsOf('PUT', '/block'), isEmpty);
      await unmount(tester);
    });

    testWidgets('a block that fails hands nothing', (tester) async {
      await pump(tester);
      server.respondWith('PUT', '/block', 500);

      await blockEveComment(tester);

      expect(hiddenInComments(tester), isNull);
      await unmount(tester);
    });

    testWidgets('the author of a trail on this device is handed down while the '
        'trail stays', (tester) async {
      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
      await pump(tester);
      await openTab(tester, 'Comments');
      final reload = server.hold('GET', commentsPath);

      await blockFromMenu(tester);

      expect(hiddenInComments(tester), 'actor-bob');
      expect(find.byType(BlockedNotice), findsNothing);
      expect(find.text('trail_of_bob'), findsOneWidget);
      reload.complete();
      await settle(tester);
      await unmount(tester);
    });

    testWidgets('an unblock of that author from the trail menu ends it', (
      tester,
    ) async {
      store.rows<TrailEntity>().add(downloaded('trail_of_bob'));
      await pump(tester);
      await openTab(tester, 'Comments');
      final reload = server.hold('GET', commentsPath);
      await blockFromMenu(tester);
      expect(hiddenInComments(tester), 'actor-bob');

      await openMenu(tester);
      await tester.tap(menuItem('Unblock user'));
      await settle(tester);

      expect(hiddenInComments(tester), isNull);
      reload.complete();
      await settle(tester);
      await unmount(tester);
    });

    testWidgets('stays while the reload is held and ends when it has landed', (
      tester,
    ) async {
      await pump(tester);
      late Completer<void> gate;
      await blockEveComment(
        tester,
        beforeConfirm: () => gate = server.hold('GET', commentsPath),
      );
      expect(hiddenInComments(tester), 'actor-eve');

      gate.complete();
      await settle(tester);

      expect(hiddenInComments(tester), isNull);
      await unmount(tester);
    });

    testWidgets('stays when the reload fails and ends with the next answer', (
      tester,
    ) async {
      final container = await pump(tester);
      await blockEveComment(
        tester,
        beforeConfirm: () => server.respondWith('GET', commentsPath, 500),
      );
      expect(hiddenInComments(tester), 'actor-eve');

      server.clearOverrides();
      container.invalidate(commentProvider('trail_of_bob'));
      await settle(tester);

      expect(hiddenInComments(tester), isNull);
      await unmount(tester);
    });

    testWidgets('ends when the summit logs have been loaded again', (
      tester,
    ) async {
      await pump(tester);
      await openTab(tester, 'Summit Book');
      await openRowMenu(tester, 'Actions for the summit log by @eve');
      final reload = server.hold('GET', '/summit-log');
      await confirm(tester);
      expect(hiddenInLogs(tester), 'actor-eve');

      reload.complete();
      await settle(tester);

      expect(hiddenInLogs(tester), isNull);
      await unmount(tester);
    });

    testWidgets('ends with the first answer of a list opened after the block', (
      tester,
    ) async {
      await pump(tester);
      late Completer<void> reload;
      await blockEveComment(
        tester,
        beforeConfirm: () => reload = server.hold('GET', commentsPath),
      );
      expect(hiddenInComments(tester), 'actor-eve');

      await openTab(tester, 'Summit Book');

      expect(hiddenInLogs(tester), isNull);
      reload.complete();
      await settle(tester);
      await unmount(tester);
    });

    testWidgets(
      'takes the comments of the blocked author off before the reload '
      'answers and lists them again when the answer has them',
      (tester) async {
        await pump(tester);
        late Completer<void> reload;

        await blockEveComment(
          tester,
          beforeConfirm: () =>
              reload = server.hold('GET', '/trail/trail_of_bob/comment'),
        );

        expect(find.text('Comment by eve'), findsNothing);
        expect(find.text('Comment by bob'), findsOneWidget);
        expect(find.text('Comment by twin'), findsOneWidget);
        expect(hiddenInComments(tester), 'actor-eve');

        server.unblockFor('user-me', 'actor-eve');
        reload.complete();
        await settle(tester);

        expect(find.text('Comment by eve'), findsOneWidget);
        expect(hiddenInComments(tester), isNull);
        await unmount(tester);
      },
    );

    testWidgets('keeps the comments of the blocked author out when the answer '
        'leaves them out', (tester) async {
      await pump(tester);
      late Completer<void> reload;

      await blockEveComment(
        tester,
        beforeConfirm: () => reload = server.hold('GET', commentsPath),
      );
      reload.complete();
      await settle(tester);

      expect(find.text('Comment by eve'), findsNothing);
      expect(find.text('Comment by bob'), findsOneWidget);
      expect(hiddenInComments(tester), isNull);
      await unmount(tester);
    });

    testWidgets('takes the logs of the blocked author off before the reload '
        'answers and lists them again when the answer has them', (
      tester,
    ) async {
      await pump(tester);
      await openTab(tester, 'Summit Book');
      await openRowMenu(tester, 'Actions for the summit log by @eve');
      final reload = server.hold('GET', '/summit-log');
      await confirm(tester);

      expect(find.text('Log by eve'), findsNothing);
      expect(find.text('Log by bob'), findsOneWidget);
      expect(find.text('Log by twin'), findsOneWidget);
      expect(hiddenInLogs(tester), 'actor-eve');

      server.unblockFor('user-me', 'actor-eve');
      reload.complete();
      await settle(tester);

      expect(find.text('Log by eve'), findsOneWidget);
      expect(hiddenInLogs(tester), isNull);
      await unmount(tester);
    });

    testWidgets('keeps the logs of the blocked author out when the answer '
        'leaves them out', (tester) async {
      await pump(tester);
      await openTab(tester, 'Summit Book');
      await openRowMenu(tester, 'Actions for the summit log by @eve');
      final reload = server.hold('GET', '/summit-log');
      await confirm(tester);
      reload.complete();
      await settle(tester);

      expect(find.text('Log by eve'), findsNothing);
      expect(find.text('Log by bob'), findsOneWidget);
      expect(hiddenInLogs(tester), isNull);
      await unmount(tester);
    });

    testWidgets('the summit book shows none of the logs of an author blocked '
        'from a comment', (tester) async {
      await pump(tester);
      await openTab(tester, 'Summit Book');
      expect(find.text('Log by eve'), findsOneWidget);

      await blockEveComment(tester);
      await openTab(tester, 'Summit Book');

      expect(find.text('Log by eve'), findsNothing);
      expect(find.text('Log by bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('is not handed down for the author whose content is shown', (
      tester,
    ) async {
      await pump(tester);
      await openTab(tester, 'Comments');
      await openRowMenu(
        tester,
        'Actions for the comment by @bob@other.example',
      );
      await confirm(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);

      await tester.ensureVisible(find.text('Show anyway'));
      await tester.pump();
      await tester.tap(find.text('Show anyway'));
      await settle(tester);

      expect(
        tester.widget<TrailPanel>(find.byType(TrailPanel)).hiddenAuthorId,
        isNull,
      );
      await openTab(tester, 'Comments');
      expect(hiddenInComments(tester), isNull);
      expect(find.text('Comment by bob'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('the bars of a trail', () {
    setUpAll(loadAppFont);

    testWidgets(
      'keep the button labels on one line at 320 dp with large text',
      (tester) async {
        await pump(
          tester,
          location: '/trail/trail_of_eve',
          size: const Size(320, 1200),
          textScale: 2.0,
          theme: AppTheme.createTheme(Brightness.light),
        );

        for (final label in ['Download', 'Navigate']) {
          expect(lineCount(tester, find.text(label)), 1, reason: label);
        }
        // The page leaves 72 px for the bar.
        expect(
          tester.getTopLeft(bottomBar).dy,
          greaterThanOrEqualTo(1200 - 72),
        );
        await unmount(tester);
      },
    );

    testWidgets('name the back button for screen readers', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, theme: AppTheme.createTheme(Brightness.light));

      expect(
        tester.getSemantics(find.byType(BackButtonIcon)),
        isSemantics(label: 'Back', isButton: true),
      );
      semantics.dispose();
      await unmount(tester);
    });
  });

  group('the notice at a large text size', () {
    testWidgets('wraps its menu and its buttons without an overflow', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);

      tester.view.physicalSize = const Size(320, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      await settle(tester);
      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(tester.takeException(), isNull);

      await openMenu(tester);
      expect(menuItem('Unblock user'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  });
}
