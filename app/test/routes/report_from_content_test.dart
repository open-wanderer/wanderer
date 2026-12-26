// Reports from the menus of the real list, profile, comment and summit log
// screens with the real report screen and the fake server.
// Only the signed-in user and the server are replaced.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:objectbox/objectbox.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/trail/comment_list.dart';
import 'package:wanderer/components/trail/summit_log_list.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/comment.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/routes/list_detail_screen.dart';
import 'package:wanderer/routes/profile_screen.dart';
import 'package:wanderer/routes/report_screen.dart';

import '../provider/moderation/moderation_test_server.dart';

UserEntity _user(String id) => UserEntity(
  id: id,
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

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => _user('user-me');
}

class _SwitchableAuth extends Auth {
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

class _Offline extends OnlineStatus {
  @override
  bool build() => false;
}

class _Connection extends OnlineStatus {
  @override
  bool build() => true;

  void set(bool online) => state = online;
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
  username: 'Bob Remote',
  domain: 'other.example',
);
const _server = TestActor(
  id: 'actor-server',
  preferredUsername: 'wanderer',
  username: 'Instance',
  domain: 'other.example',
  actorType: 'instance',
);

const _trailId = 'trail_of_eve';
const _lead = 'The admins of this server will review your report.';

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _Host extends StatefulWidget {
  const _Host({required this.trail, required this.tabBarFocus});

  final Trail trail;
  final FocusNode tabBarFocus;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  String? _hiddenAuthorId;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Focus(focusNode: widget.tabBarFocus, child: const Text('tab bar')),
          CommentList(
            trail: widget.trail,
            availableOffline: false,
            tabBarFocus: widget.tabBarFocus,
            onTrailAuthorBlocked: (_) {},
            hiddenAuthorId: _hiddenAuthorId,
            onRowAuthorBlocked: (id) => setState(() => _hiddenAuthorId = id),
            onHiddenAuthorReloaded: () =>
                setState(() => _hiddenAuthorId = null),
          ),
          SummitLogList(
            trail: widget.trail,
            availableOffline: false,
            tabBarFocus: widget.tabBarFocus,
            onTrailAuthorBlocked: (_) {},
            hiddenAuthorId: _hiddenAuthorId,
            onRowAuthorBlocked: (id) => setState(() => _hiddenAuthorId = id),
            onHiddenAuthorReloaded: () =>
                setState(() => _hiddenAuthorId = null),
          ),
        ],
      ),
    ),
  );
}

void main() {
  late ModerationTestServer server;
  late FocusNode tabBarFocus;

  setUp(() {
    tabBarFocus = FocusNode(debugLabel: 'test tab bar');
    server = ModerationTestServer()
      ..addActor(_me)
      ..addActor(_bob)
      ..addActor(_server)
      ..trails.addAll(const [
        TestTrail('trail_of_bob', 'actor-bob'),
        TestTrail(_trailId, 'actor-eve'),
      ])
      ..lists.addAll(const [
        TestList('list_of_bob', 'actor-bob', trailIds: [_trailId]),
        TestList('list_of_me', 'actor-me', trailIds: [_trailId]),
      ])
      ..comments.addAll(const [
        TestComment(
          'comment_of_bob',
          _trailId,
          'actor-bob',
          '<p>Hello <b>world</b></p>',
        ),
        TestComment('comment_of_me', _trailId, 'actor-me', 'Mine'),
      ])
      ..summitLogs.addAll(const [
        TestSummitLog('log_of_bob', _trailId, 'actor-bob'),
        TestSummitLog('log_of_me', _trailId, 'actor-me'),
      ]);
  });

  tearDown(() => tabBarFocus.dispose());

  late GoRouter router;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    String location = '/list/list_of_bob',
    Size size = const Size(800, 3000),
    double textScale = 1.0,
    bool online = true,
    bool switchableAuth = false,
    bool switchableConnection = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final trail = Trail.fromJson({
      ...const TestTrail(_trailId, 'actor-eve').toRecord(),
      'expand': {
        'author': const TestActor(
          id: 'actor-eve',
          preferredUsername: 'eve',
          domain: 'third.example',
        ).toJson(),
      },
    });
    router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(
          path: '/list/:id',
          builder: (context, state) =>
              ListDetailScreen(id: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/profile/:handle',
          builder: (context, state) =>
              ProfileScreen(handle: state.pathParameters['handle']),
        ),
        GoRoute(
          path: '/host',
          builder: (context, state) =>
              _Host(trail: trail, tabBarFocus: tabBarFocus),
        ),
        GoRoute(
          path: '/report',
          builder: (context, state) =>
              ReportScreen(target: state.extra as ReportTarget),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          if (switchableAuth)
            authProvider.overrideWith(_SwitchableAuth.new)
          else
            authProvider.overrideWith(_StubAuth.new),
          objectBoxProvider.overrideWithValue(_FakeStore()),
          unitProvider.overrideWithValue('metric'),
          terrainElevationAvailableProvider.overrideWithValue(true),
          trailSyncProvider.overrideWith(() => _StubTrailSync()),
          mapStyleJsonProvider.overrideWith(
            (ref) => Completer<String>().future,
          ),
          if (switchableConnection)
            onlineStatusProvider.overrideWith(_Connection.new)
          else if (!online)
            onlineStatusProvider.overrideWith(_Offline.new),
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

  Finder menuItem(String label) => find.widgetWithText(ListTile, label);

  List<String> menuLabels(WidgetTester tester) => [
    for (final tile in tester.widgetList<ListTile>(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is PopupMenuItem),
        matching: find.byType(ListTile),
      ),
    ))
      (tile.title as Text).data!,
  ];

  /// The trigger of the menu of the list or the profile.
  final screenMenu = find.byWidgetPredicate((w) => w is PopupMenuButton);

  Finder cardTrigger(String label) =>
      find.byWidgetPredicate((w) => w is IconButton && w.tooltip == label);

  Future<void> openScreenMenu(WidgetTester tester) async {
    await tester.tap(screenMenu);
    await tester.pumpAndSettle();
  }

  Future<void> openCardMenu(WidgetTester tester, String label) async {
    await tester.tap(cardTrigger(label).first);
    await tester.pumpAndSettle();
  }

  List<LoggedRequest> puts() => server.requestsOf('PUT', '/report/form');

  Map<String, String> fieldsOf(LoggedRequest r) => {
    for (final f in (r.body as FormData).fields) f.key: f.value,
  };

  /// Fills in and sends the form that is open.
  Future<void> sendReport(WidgetTester tester) async {
    await tester.tap(
      find.widgetWithText(RadioListTile<ReportCategory>, 'Spam'),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Unwanted ads.');
    await tester.pump();
    await tester.tap(find.text('Send report'));
    await tester.pumpAndSettle();
  }

  Finder inFooter(Finder f) => find.descendant(
    of: find.byKey(const ValueKey('report footer')),
    matching: f,
  );

  Finder focusedText(String text) {
    final focus = FocusManager.instance.primaryFocus?.context;
    return find.descendant(
      of: find.byElementPredicate((e) => e == focus),
      matching: find.text(text),
    );
  }

  bool focused(WidgetTester tester, Finder finder) {
    final focus = FocusManager.instance.primaryFocus;
    final context = focus?.context;
    if (focus == null || focus is FocusScopeNode || context == null) {
      return false;
    }
    final element = tester.element(finder);
    var found = false;
    context.visitAncestorElements((e) {
      if (e == element) found = true;
      return !found;
    });
    element.visitAncestorElements((e) {
      if (e == context) found = true;
      return !found;
    });
    return found || element == context;
  }

  group('the form opens from the menu of', () {
    testWidgets('a list', (tester) async {
      await pump(tester);
      await openScreenMenu(tester);

      await tester.tap(menuItem('Report list'));
      await tester.pumpAndSettle();

      expect(find.text('Report list'), findsOneWidget);
      expect(find.text('list_of_bob'), findsOneWidget);
      expect(find.text('by @bob@other.example'), findsOneWidget);

      await sendReport(tester);
      final fields = fieldsOf(puts().single);
      expect(fields['target_kind'], 'list');
      expect(fields['target_id'], 'list_of_bob');
      await unmount(tester);
    });

    testWidgets('a profile', (tester) async {
      await pump(tester, location: '/profile/@bob@other.example');
      await openScreenMenu(tester);

      await tester.tap(menuItem('Report profile'));
      await tester.pumpAndSettle();

      expect(find.text('Report profile'), findsOneWidget);
      expect(find.text('Bob Remote'), findsOneWidget);
      expect(find.text('@bob@other.example'), findsWidgets);
      expect(find.textContaining('by @bob'), findsNothing);

      await sendReport(tester);
      final fields = fieldsOf(puts().single);
      expect(fields['target_kind'], 'actor');
      expect(fields['target_id'], 'actor-bob');
      await unmount(tester);
    });

    testWidgets('a comment, with a plain text preview', (tester) async {
      await pump(tester, location: '/host');
      await openCardMenu(
        tester,
        'Actions for the comment by @bob@other.example',
      );

      await tester.tap(menuItem('Report comment'));
      await tester.pumpAndSettle();

      expect(find.text('Report comment'), findsOneWidget);
      expect(find.text('Hello world'), findsOneWidget);
      expect(find.textContaining('<b>'), findsNothing);

      await sendReport(tester);
      final fields = fieldsOf(puts().single);
      expect(fields['target_kind'], 'comment');
      expect(fields['target_id'], 'comment_of_bob');
      await unmount(tester);
    });

    testWidgets('a summit log', (tester) async {
      await pump(tester, location: '/host');
      await openCardMenu(
        tester,
        'Actions for the summit log by @bob@other.example',
      );

      await tester.tap(menuItem('Report summit log'));
      await tester.pumpAndSettle();

      expect(find.text('Report summit log'), findsOneWidget);
      expect(find.text('Summit log on May 1, 2024'), findsOneWidget);

      await sendReport(tester);
      final fields = fieldsOf(puts().single);
      expect(fields['target_kind'], 'summit_log');
      expect(fields['target_id'], 'log_of_bob');
      await unmount(tester);
    });

    testWidgets('a comment, cut at 120 characters', (tester) async {
      server.comments
        ..removeWhere((c) => c.id == 'comment_of_bob')
        ..add(TestComment('long_comment', _trailId, 'actor-bob', 'x' * 300));
      await pump(tester, location: '/host');
      await openCardMenu(
        tester,
        'Actions for the comment by @bob@other.example',
      );

      await tester.tap(menuItem('Report comment'));
      await tester.pumpAndSettle();

      final box = find.byWidgetPredicate(
        (w) => w is Text && (w.data?.startsWith('x') ?? false),
      );
      expect(box, findsOneWidget);
      expect((tester.widget<Text>(box).data!).length, lessThanOrEqualTo(121));
      await unmount(tester);
    });
  });

  group('the menu', () {
    testWidgets('lists Report before Block user', (tester) async {
      await pump(tester);
      await openScreenMenu(tester);

      expect(menuLabels(tester), ['Report list', 'Block user']);
      await unmount(tester);
    });

    testWidgets('keeps Report next to Unblock user for a blocked author', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);

      await openScreenMenu(tester);

      expect(menuLabels(tester), ['Report list', 'Unblock user']);
      await unmount(tester);
    });

    testWidgets('of a server itself has Block user and no Report', (
      tester,
    ) async {
      await pump(tester, location: '/profile/@wanderer@other.example');

      await openScreenMenu(tester);

      expect(menuLabels(tester), ['Block user']);
      await unmount(tester);
    });

    testWidgets('is missing on a list of the user', (tester) async {
      await pump(tester, location: '/list/list_of_me');

      expect(screenMenu, findsNothing);
      await unmount(tester);
    });

    testWidgets('is missing on an own comment and summit log', (tester) async {
      await pump(tester, location: '/host');

      expect(cardTrigger('Actions for the comment by @tester'), findsNothing);
      expect(
        cardTrigger('Actions for the summit log by @tester'),
        findsNothing,
      );
      await unmount(tester);
    });

    testWidgets('is missing on the own profile', (tester) async {
      server.addActor(
        const TestActor(id: 'actor-me', preferredUsername: 'tester'),
      );
      await pump(tester, location: '/profile/@tester');

      expect(find.text('Report profile'), findsNothing);
      await unmount(tester);
    });

    testWidgets('offline shows the offline toast and opens nothing', (
      tester,
    ) async {
      final container = await pump(tester, online: false);
      await openScreenMenu(tester);

      await tester.tap(menuItem('Report list'));
      await tester.pumpAndSettle();

      expect(find.text('Send report'), findsNothing);
      expect(container.read(toastProvider), hasLength(1));
      await unmount(tester);
    });
  });

  group('the sent stage', () {
    const offer =
        'You can also block @bob@other.example. Blocking has these effects:';

    Future<ProviderContainer> reportedList(
      WidgetTester tester, {
      String location = '/list/list_of_bob',
      Size size = const Size(800, 3000),
      double textScale = 1.0,
      bool switchableAuth = false,
      bool switchableConnection = false,
    }) async {
      final container = await pump(
        tester,
        location: location,
        size: size,
        textScale: textScale,
        switchableAuth: switchableAuth,
        switchableConnection: switchableConnection,
      );
      await openScreenMenu(tester);
      await tester.tap(menuItem('Report list'));
      await tester.pumpAndSettle();
      await sendReport(tester);
      return container;
    }

    testWidgets('offers Block user with the four effects below Done', (
      tester,
    ) async {
      await reportedList(tester);

      expect(find.text('Report sent'), findsOneWidget);
      expect(find.text(_lead), findsOneWidget);
      expect(find.text(offer), findsOneWidget);
      expect(
        find.textContaining('Their trails, lists, summit logs and comments'),
        findsOneWidget,
      );
      expect(
        find.text('Trail and list shares between you are revoked.'),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.text('Done')).dy,
        lessThan(tester.getTopLeft(find.text('Block user')).dy),
      );
      await unmount(tester);
    });

    testWidgets('blocks without a question and the list shows the notice', (
      tester,
    ) async {
      await reportedList(tester);

      await tester.tap(find.text('Block user'));
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      await settle(tester);

      expect(find.text('Report sent'), findsNothing);
      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(server.blockedBy('user-me'), {'actor-bob'});
      expect(focusedText('You blocked this user'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('blocks from the report of a profile', (tester) async {
      await pump(tester, location: '/profile/@bob@other.example');
      await openScreenMenu(tester);
      await tester.tap(menuItem('Report profile'));
      await tester.pumpAndSettle();
      await sendReport(tester);

      await tester.tap(find.text('Block user'));
      await settle(tester);

      expect(find.text('Report sent'), findsNothing);
      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(focusedText('You blocked this user'), findsOneWidget);
      await unmount(tester);
    });

    for (final (screen, location, item, path) in [
      ('list', '/list/list_of_bob', 'Report list', '/list/list_of_bob'),
      (
        'profile',
        '/profile/@bob@other.example',
        'Report profile',
        '/profile/@bob@other.example',
      ),
    ]) {
      Future<void> blockFromReport(WidgetTester tester) async {
        await openScreenMenu(tester);
        await tester.tap(menuItem(item));
        await tester.pumpAndSettle();
        await sendReport(tester);
        await tester.tap(find.text('Block user'));
        await settle(tester);
      }

      testWidgets('a block turns the $screen into the notice before it is read '
          'again', (tester) async {
        await pump(tester, location: location);
        final before = server.requestsOf('GET', path).length;
        final reload = server.hold('GET', path);

        await blockFromReport(tester);

        expect(server.requestsOf('GET', path).length, greaterThan(before));
        expect(find.byType(BlockedNotice), findsOneWidget);
        expect(focusedText('You blocked this user'), findsOneWidget);
        reload.complete();
        await settle(tester);
        expect(find.byType(BlockedNotice), findsOneWidget);
        await unmount(tester);
      });

      testWidgets('a block turns the $screen into the notice when reading it '
          'again fails', (tester) async {
        await pump(tester, location: location);
        server.respondWith('GET', path, 500, {'message': 'x'});

        await blockFromReport(tester);

        expect(find.byType(BlockedNotice), findsOneWidget);
        await openScreenMenu(tester);
        expect(menuItem('Unblock user'), findsOneWidget);
        expect(menuItem('Block user'), findsNothing);
        await unmount(tester);
      });
    }

    testWidgets(
      'removes the author from both tabs and toasts after the close',
      (tester) async {
        final container = await pump(tester, location: '/host');
        await openCardMenu(
          tester,
          'Actions for the comment by @bob@other.example',
        );
        await tester.tap(menuItem('Report comment'));
        await tester.pumpAndSettle();
        await sendReport(tester);
        final hold = server.hold('PUT', '/block');

        await tester.tap(find.text('Block user'));
        await tester.pump(const Duration(milliseconds: 50));
        expect(container.read(toastProvider), isEmpty);
        expect(find.text('Report sent'), findsOneWidget);

        hold.complete();
        await settle(tester);

        expect(find.text('Report sent'), findsNothing);
        expect(
          cardTrigger('Actions for the comment by @bob@other.example'),
          findsNothing,
        );
        expect(
          cardTrigger('Actions for the summit log by @bob@other.example'),
          findsNothing,
        );
        expect(tabBarFocus.hasPrimaryFocus, isTrue);
        expect(
          [for (final t in container.read(toastProvider)) t.text],
          ['Blocked @bob@other.example. You no longer see their content.'],
        );
        await unmount(tester);
      },
    );

    testWidgets('leaves the offer out when the author is blocked', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(tester);
      await openScreenMenu(tester);
      await tester.tap(menuItem('Report list'));
      await tester.pumpAndSettle();

      await sendReport(tester);

      expect(find.text('Report sent'), findsOneWidget);
      expect(find.text(offer), findsNothing);
      expect(find.text('Block user'), findsNothing);
      await unmount(tester);
    });

    testWidgets('a failed block keeps the screen and focuses Block user', (
      tester,
    ) async {
      await reportedList(tester);
      server.respondWith('PUT', '/block', 500);

      await tester.tap(find.text('Block user'));
      await settle(tester);

      expect(find.text('Report sent'), findsOneWidget);
      expect(
        inFooter(find.text('The user could not be blocked. Please try again.')),
        findsOneWidget,
      );
      expect(focused(tester, find.text('Block user')), isTrue);
      expect(server.blockedBy('user-me'), isEmpty);
      await unmount(tester);
    });

    testWidgets(
      'the cap names the limit, disables Block user and focuses Done',
      (tester) async {
        await reportedList(tester);
        server.respondWith('PUT', '/block', 400, {
          'data': {
            'blocked': {'code': 'block_limit'},
          },
        });

        await tester.tap(find.text('Block user'));
        await settle(tester);

        expect(
          inFooter(
            find.text(
              'You can block up to 2,000 users. Unblock someone before blocking another.',
            ),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Block user'),
              )
              .onPressed,
          isNull,
        );
        expect(focused(tester, find.text('Done')), isTrue);
        await unmount(tester);
      },
    );

    testWidgets(
      'shows loading, disables Done and ignores back while blocking',
      (tester) async {
        await reportedList(tester);
        final hold = server.hold('PUT', '/block');
        final handle = tester.ensureSemantics();

        await tester.tap(find.text('Block user'));
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.bySemanticsLabel('Blocking user'), findsOneWidget);
        expect(
          tester
              .widget<ElevatedButton>(
                find.widgetWithText(ElevatedButton, 'Done'),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(find.byType(BackButtonIcon));
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('Report sent'), findsOneWidget);

        hold.complete();
        await settle(tester);
        expect(find.text('Report sent'), findsNothing);
        handle.dispose();
        await unmount(tester);
      },
    );

    testWidgets('offline sends nothing and shows the offline toast', (
      tester,
    ) async {
      final container = await reportedList(tester, switchableConnection: true);
      (container.read(onlineStatusProvider.notifier) as _Connection).set(false);
      await tester.pump();

      await tester.tap(find.text('Block user'));
      await settle(tester);

      expect(server.requestsOf('PUT', '/block'), isEmpty);
      expect(container.read(toastProvider), hasLength(1));
      expect(find.text('Report sent'), findsOneWidget);
      expect(focused(tester, find.text('Block user')), isTrue);
      await unmount(tester);
    });

    testWidgets('another account sends nothing and closes the screen', (
      tester,
    ) async {
      final container = await reportedList(tester, switchableAuth: true);
      server.account = 'user-other';
      (container.read(authProvider.notifier) as _SwitchableAuth).switchTo(
        'user-other',
      );
      await tester.pump();

      if (find.text('Block user').evaluate().isNotEmpty) {
        await tester.tap(find.text('Block user'));
      }
      await settle(tester);

      expect(server.requestsOf('PUT', '/block'), isEmpty);
      expect(find.text('Report sent'), findsNothing);
      await unmount(tester);
    });

    testWidgets('an answer after an account switch does nothing', (
      tester,
    ) async {
      final container = await reportedList(tester, switchableAuth: true);
      final hold = server.hold('PUT', '/block');
      await tester.tap(find.text('Block user'));
      await tester.pump(const Duration(milliseconds: 50));

      server.account = 'user-other';
      (container.read(authProvider.notifier) as _SwitchableAuth).switchTo(
        'user-other',
      );
      await tester.pump();
      hold.complete();
      await settle(tester);

      expect(find.text('Report sent'), findsNothing);
      expect(find.byType(BlockedNotice), findsNothing);
      expect(container.read(toastProvider), isEmpty);
      await unmount(tester);
    });
  });

  group('the targets', () {
    test('a target offers the block unless the record carries one', () {
      final target = ReportTarget.profile(_bob.toActor())!;

      expect(target.authorBlocked, isFalse);
      expect(target.withAuthorBlocked(true).authorBlocked, isTrue);
      expect(target.withAuthorBlocked(true).id, target.id);
      expect(target.withAuthorBlocked(true).title, target.title);
    });

    test('a profile of a server itself is flagged', () {
      expect(ReportTarget.profile(_server.toActor())!.isInstance, isTrue);
      expect(ReportTarget.profile(_bob.toActor())!.isInstance, isFalse);
    });

    test('a profile is named by its name or else by its user name', () {
      expect(ReportTarget.profile(_bob.toActor())!.title, 'Bob Remote');
      expect(
        ReportTarget.profile(_bob.toActor().copyWith(username: ''))!.title,
        'bob',
      );
    });

    test('a profile without an id has no target', () {
      expect(ReportTarget.profile(_bob.toActor().copyWith(id: '')), isNull);
    });

    test('content without a known author has no target', () {
      expect(ReportTarget.trail(Trail.empty().copyWith(id: 'trail1')), isNull);
      final comment = Comment.fromJson(
        const TestComment('comment1', _trailId, 'actor-bob').toRecord(null),
      );
      expect(ReportTarget.comment(comment), isNull);
    });

    test('the actor type is read from the record', () {
      expect(_server.toActor().actorType, 'instance');
      expect(_bob.toActor().actorType, isNull);
    });
  });
}
