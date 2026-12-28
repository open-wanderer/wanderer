// The comment and summit log lists with the real providers and the fake
// server. Only the signed-in user and the server are replaced.

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/moderation/content_actions_menu.dart';
import 'package:wanderer/components/moderation/item_focus_nodes.dart';
import 'package:wanderer/components/trail/comment_list.dart';
import 'package:wanderer/components/trail/summit_log_card.dart';
import 'package:wanderer/components/trail/summit_log_elevation_menu.dart';
import 'package:wanderer/components/trail/summit_log_list.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';

import '../../provider/moderation/moderation_test_server.dart';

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
const _eve = TestActor(
  id: 'actor-eve',
  preferredUsername: 'eve',
  domain: 'third.example',
);
const _ann = TestActor(
  id: 'actor-ann',
  preferredUsername: 'ann',
  username: 'Ann',
);

const _trailId = 'trail_of_eve';

/// Pumps for a while instead of waiting for the frames to stop: a spinner
/// never stops animating.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _Host extends StatelessWidget {
  const _Host({
    required this.trail,
    required this.tabBarFocus,
    required this.availableOffline,
    required this.onTrailAuthorBlocked,
    this.revealedAuthorId,
    this.extra,
  });

  final Widget? extra;
  final String? revealedAuthorId;
  final Trail trail;
  final FocusNode tabBarFocus;
  final bool availableOffline;
  final ValueChanged<ViewerBlock> onTrailAuthorBlocked;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Focus(focusNode: tabBarFocus, child: const Text('tab bar')),
          CommentList(
            trail: trail,
            revealedAuthorId: revealedAuthorId,
            availableOffline: availableOffline,
            tabBarFocus: tabBarFocus,
            onTrailAuthorBlocked: onTrailAuthorBlocked,
          ),
          SummitLogList(
            trail: trail,
            availableOffline: availableOffline,
            tabBarFocus: tabBarFocus,
            onTrailAuthorBlocked: onTrailAuthorBlocked,
          ),
          ?extra,
        ],
      ),
    ),
  );
}

void main() {
  late ModerationTestServer server;
  late FocusNode tabBarFocus;
  late int trailAuthorBlocked;

  setUp(() {
    tabBarFocus = FocusNode(debugLabel: 'test tab bar');
    trailAuthorBlocked = 0;
    server = ModerationTestServer()
      ..addActor(_me)
      ..addActor(_bob)
      ..addActor(_twin)
      ..addActor(_eve)
      ..addActor(_ann)
      ..trails.add(const TestTrail(_trailId, 'actor-eve'));
  });

  tearDown(() => tabBarFocus.dispose());

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    bool availableOffline = false,
    Size size = const Size(800, 3000),
    double textScale = 1.0,
    String? revealedAuthorId,
    Widget? extra,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final trail = Trail.fromJson({
      ...const TestTrail(_trailId, 'actor-eve').toRecord(),
      'expand': {'author': _eve.toJson()},
    });

    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_StubAuth.new),
          unitProvider.overrideWithValue('metric'),
          terrainElevationAvailableProvider.overrideWithValue(true),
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
          home: _Host(
            trail: trail,
            tabBarFocus: tabBarFocus,
            availableOffline: availableOffline,
            onTrailAuthorBlocked: (_) => trailAuthorBlocked++,
            revealedAuthorId: revealedAuthorId,
            extra: extra,
          ),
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

  String comment(String handle) => 'Actions for the comment by $handle';
  String log(String handle) => 'Actions for the summit log by $handle';

  Finder trigger(String label) =>
      find.byWidgetPredicate((w) => w is IconButton && w.tooltip == label);

  Future<void> blockVia(WidgetTester tester, String label) async {
    await tester.tap(trigger(label).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Block user'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Block user'),
      ),
    );
    await settle(tester);
  }

  List<String> toasts(ProviderContainer c) => [
    for (final t in c.read(toastProvider)) t.text,
  ];

  FocusNode? triggerNode(WidgetTester tester, String label) =>
      tester.widget<IconButton>(trigger(label)).focusNode;

  group('the menu on a comment', () {
    setUp(
      () => server.comments.addAll(const [
        TestComment('c_bob', _trailId, 'actor-bob', 'Comment by bob'),
        TestComment('c_me', _trailId, 'actor-me', 'Comment by me'),
      ]),
    );

    testWidgets('has a trigger of at least 48 x 48 that names the author', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pump(tester);

      final button = trigger(comment('@bob@other.example'));
      expect(button, findsOneWidget);
      expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      expect(
        tester.getSemantics(button).getSemanticsData().tooltip,
        comment('@bob@other.example'),
      );
      semantics.dispose();
      await unmount(tester);
    });

    testWidgets('is not offered on the own comment', (tester) async {
      await pump(tester);

      expect(find.text('Comment by me'), findsOneWidget);
      expect(find.byType(ContentActionsMenu), findsOneWidget);
      expect(trigger(comment('@tester')), findsNothing);
      await unmount(tester);
    });

    testWidgets('names the author with the name and the handle', (
      tester,
    ) async {
      server.comments.add(
        const TestComment('c_ann', _trailId, 'actor-ann', 'Comment by ann'),
      );
      await pump(tester);

      expect(find.text('Bob (@bob@other.example)'), findsOneWidget);
      expect(find.text('Ann (@ann)'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('keeps a comment without an author and gives it no menu', (
      tester,
    ) async {
      server.comments.add(
        const TestComment('c_none', _trailId, '', 'Orphan comment'),
      );
      await pump(tester);

      expect(find.text('Orphan comment'), findsOneWidget);
      expect(find.byType(ContentActionsMenu), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('does not overflow with a long handle at a large text size', (
      tester,
    ) async {
      final longName = 'n' * 60;
      server
        ..addActor(
          TestActor(
            id: 'actor-long',
            preferredUsername: longName,
            domain: 'very.long.domain.example',
            username: 'Long Name',
          ),
        )
        ..comments.add(
          const TestComment('c_long', _trailId, 'actor-long', 'Long comment'),
        )
        ..summitLogs.add(
          const TestSummitLog('s_long', _trailId, 'actor-long', text: 'Long'),
        );
      await pump(tester, size: const Size(320, 3000), textScale: 2.0);

      expect(tester.takeException(), isNull);
      expect(find.byType(ContentActionsMenu), findsNWidgets(3));
      await unmount(tester);
    });
  });

  group('the menu on a summit log', () {
    setUp(
      () => server.summitLogs.addAll(const [
        TestSummitLog('s_bob', _trailId, 'actor-bob', text: 'Log by bob'),
        TestSummitLog(
          's_me',
          _trailId,
          'actor-me',
          text: 'Log by me',
          gpx: 'me.gpx',
        ),
        TestSummitLog(
          's_eve',
          _trailId,
          'actor-eve',
          text: 'Log by eve',
          gpx: 'eve.gpx',
        ),
      ]),
    );

    testWidgets('has a trigger of at least 48 x 48 that names the author', (
      tester,
    ) async {
      await pump(tester);

      final button = trigger(log('@bob@other.example'));
      expect(button, findsOneWidget);
      expect(tester.getSize(button).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      await unmount(tester);
    });

    testWidgets('shows the whole date at a large text size', (tester) async {
      await pump(tester, size: const Size(402, 3000), textScale: 2.0);

      final dates = find.descendant(
        of: find.byType(SummitLogCard),
        matching: find.textContaining(RegExp(r'^[A-Z][a-z]+ \d+, \d{4}$')),
      );
      expect(dates, findsNWidgets(3));
      for (final element in dates.evaluate()) {
        final text = find.byElementPredicate((e) => e == element);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: text, matching: find.byType(RichText)),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
      }
      await unmount(tester);
    });

    testWidgets('keeps the elevation menu on the own log with a gpx', (
      tester,
    ) async {
      await pump(tester);

      final own = find.widgetWithText(SummitLogCard, 'Log by me');
      expect(
        find.descendant(of: own, matching: find.byType(SummitLogElevationMenu)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: own, matching: find.byType(ContentActionsMenu)),
        findsNothing,
      );
      await unmount(tester);
    });

    testWidgets(
      'gives the log of someone else with a gpx only the block menu',
      (tester) async {
        await pump(tester);

        final other = find.widgetWithText(SummitLogCard, 'Log by eve');
        expect(
          find.descendant(of: other, matching: find.byType(ContentActionsMenu)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: other,
            matching: find.byType(SummitLogElevationMenu),
          ),
          findsNothing,
        );
        await unmount(tester);
      },
    );

    testWidgets('names the author with the name and the handle', (
      tester,
    ) async {
      server.summitLogs.add(
        const TestSummitLog('s_ann', _trailId, 'actor-ann', text: 'Log by ann'),
      );
      await pump(tester);

      expect(find.text('Bob (@bob@other.example)'), findsOneWidget);
      expect(find.text('Ann (@ann)'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('blocking from a comment or a log', () {
    setUp(() {
      server.comments.addAll(const [
        TestComment('c_eve', _trailId, 'actor-eve', 'Comment by eve'),
        TestComment('c_bob', _trailId, 'actor-bob', 'Comment by bob'),
        TestComment('c_twin', _trailId, 'actor-twin', 'Comment by twin'),
        TestComment('c_ann', _trailId, 'actor-ann', 'Comment by ann'),
      ]);
      server.summitLogs.addAll(const [
        TestSummitLog('s_bob', _trailId, 'actor-bob', text: 'Log by bob'),
        TestSummitLog('s_twin', _trailId, 'actor-twin', text: 'Log by twin'),
        TestSummitLog('s_ann', _trailId, 'actor-ann', text: 'Log by ann'),
      ]);
    });

    testWidgets('removes that user from both lists and shows a toast', (
      tester,
    ) async {
      final container = await pump(tester);

      await blockVia(tester, comment('@bob@other.example'));

      expect(find.text('Comment by bob'), findsNothing);
      expect(find.text('Log by bob'), findsNothing);
      expect(toasts(container), [
        'Blocked @bob@other.example. You no longer see their content.',
      ]);
      expect(trailAuthorBlocked, 0);
      await unmount(tester);
    });

    testWidgets('blocks from a summit log the same way', (tester) async {
      final container = await pump(tester);

      await blockVia(tester, log('@ann'));

      expect(find.text('Comment by ann'), findsNothing);
      expect(find.text('Log by ann'), findsNothing);
      expect(toasts(container), hasLength(1));
      await unmount(tester);
    });

    testWidgets('keeps the author with the same name and another actor id', (
      tester,
    ) async {
      await pump(tester);

      await blockVia(tester, comment('@bob@other.example'));

      expect(find.text('Comment by bob'), findsNothing);
      expect(find.text('Comment by twin'), findsOneWidget);
      expect(find.text('Log by twin'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('leaves an author of the same name and handle in place', (
      tester,
    ) async {
      final container = await pump(tester);

      server.blockFor('user-me', 'actor-bob');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('Comment by bob'), findsNothing);
      expect(find.text('Log by bob'), findsNothing);
      expect(find.text('Comment by twin'), findsOneWidget);
      expect(find.text('Log by twin'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('shows the empty state when the last comment is gone', (
      tester,
    ) async {
      server.comments
        ..clear()
        ..add(const TestComment('c_bob', _trailId, 'actor-bob', 'Only bob'));
      await pump(tester);

      await blockVia(tester, comment('@bob@other.example'));

      expect(find.text('Only bob'), findsNothing);
      expect(find.text('No comments so far'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('shows what the server answered', (tester) async {
      await pump(tester);

      expect(find.text('Comment by bob'), findsOneWidget);
      expect(find.text('Log by bob'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('lets the screen turn into the notice when the trail author is '
        'blocked, without a toast', (tester) async {
      final container = await pump(tester);

      await blockVia(tester, comment('@eve@third.example'));

      expect(trailAuthorBlocked, 1);
      expect(toasts(container), isEmpty);
      await unmount(tester);
    });

    testWidgets('blocks the trail author on a log the same way', (
      tester,
    ) async {
      server.summitLogs.add(
        const TestSummitLog('s_eve', _trailId, 'actor-eve', text: 'Log by eve'),
      );
      final container = await pump(tester);

      await blockVia(tester, log('@eve@third.example'));

      expect(trailAuthorBlocked, 1);
      expect(toasts(container), isEmpty);
      await unmount(tester);
    });

    testWidgets('shows a toast and no notice for a trail on this device', (
      tester,
    ) async {
      final container = await pump(tester, availableOffline: true);

      await blockVia(tester, comment('@eve@third.example'));

      expect(trailAuthorBlocked, 0);
      expect(toasts(container), hasLength(1));
      expect(find.text('Comment by eve'), findsNothing);
      await unmount(tester);
    });
  });

  group('the menu of a revealed comment', () {
    setUp(() {
      server.comments.addAll(const [
        TestComment('c_bob', _trailId, 'actor-bob', 'Comment by bob'),
        TestComment('c_ann', _trailId, 'actor-ann', 'Comment by ann'),
        TestComment('c_eve', _trailId, 'actor-eve', 'Comment by eve'),
      ]);
      server.blockFor('user-me', 'actor-bob');
    });

    Future<void> openMenu(WidgetTester tester, String label) async {
      await tester.tap(trigger(label).first);
      await tester.pumpAndSettle();
    }

    final unblockItem = find.widgetWithText(ListTile, 'Unblock user');
    final blockItem = find.widgetWithText(ListTile, 'Block user');

    testWidgets('offers Unblock on the comment of the blocked author', (
      tester,
    ) async {
      await pump(tester, revealedAuthorId: 'actor-bob');

      expect(find.text('Comment by bob'), findsOneWidget);
      await openMenu(tester, comment('@bob@other.example'));

      expect(unblockItem, findsOneWidget);
      expect(blockItem, findsNothing);
      await unmount(tester);
    });

    testWidgets('offers Block on the comments of the others, the trail author '
        'among them', (tester) async {
      await pump(tester, revealedAuthorId: 'actor-bob');

      await openMenu(tester, comment('@ann'));
      expect(blockItem, findsOneWidget);
      expect(unblockItem, findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await openMenu(tester, comment('@eve@third.example'));
      expect(blockItem, findsOneWidget);
      await unmount(tester);
    });

    testWidgets('offers Block on a comment whose record carries no block', (
      tester,
    ) async {
      await pump(tester, revealedAuthorId: 'actor-bob');

      await openMenu(tester, comment('@ann'));

      expect(blockItem, findsOneWidget);
      expect(unblockItem, findsNothing);
      await unmount(tester);
    });

    testWidgets('unblocks by the id the comment carries', (tester) async {
      await pump(tester, revealedAuthorId: 'actor-bob');

      await openMenu(tester, comment('@bob@other.example'));
      await tester.tap(unblockItem);
      await settle(tester);

      expect(server.requestsOf('DELETE', '/block/').map((r) => r.path), [
        '/block/blk000000000001',
      ]);
      expect(server.blockedBy('user-me'), isEmpty);
      await unmount(tester);
    });

    testWidgets('lists the comment again without its block after the unblock '
        'reloaded the list', (tester) async {
      await pump(tester, revealedAuthorId: 'actor-bob');

      await openMenu(tester, comment('@bob@other.example'));
      await tester.tap(unblockItem);
      await settle(tester);

      expect(find.text('Comment by bob'), findsOneWidget);
      await openMenu(tester, comment('@bob@other.example'));
      expect(blockItem, findsOneWidget);
      await unmount(tester);
    });
  });

  group('the menu of a summit log with a block on its record', () {
    SummitLog logBy(TestActor actor, {Map<String, dynamic>? viewerBlock}) =>
        SummitLog.fromJson({
          ...TestSummitLog(
            's_${actor.preferredUsername}',
            _trailId,
            actor.id,
            text: 'Revealed log',
          ).toRecord(actor),
          'viewer_block': ?viewerBlock,
        });

    final unblockItem = find.widgetWithText(ListTile, 'Unblock user');
    final blockItem = find.widgetWithText(ListTile, 'Block user');
    final revealedLog = trigger(log('@bob@other.example'));

    testWidgets('offers Unblock and unblocks by the id of its block', (
      tester,
    ) async {
      server.blockFor('user-me', 'actor-bob');
      await pump(
        tester,
        extra: SummitLogCard(
          summitLog: logBy(
            _bob,
            viewerBlock: {
              'id': 'blk000000000001',
              'created': '2026-12-01 00:00:01.000Z',
            },
          ),
        ),
      );

      await tester.tap(revealedLog);
      await tester.pumpAndSettle();
      expect(unblockItem, findsOneWidget);
      expect(blockItem, findsNothing);
      await tester.tap(unblockItem);
      await settle(tester);

      expect(server.requestsOf('DELETE', '/block/').map((r) => r.path), [
        '/block/blk000000000001',
      ]);
      expect(server.blockedBy('user-me'), isEmpty);
      await unmount(tester);
    });

    testWidgets('offers Block when the record names no block', (tester) async {
      await pump(tester, extra: SummitLogCard(summitLog: logBy(_bob)));

      await tester.tap(revealedLog);
      await tester.pumpAndSettle();

      expect(blockItem, findsOneWidget);
      expect(unblockItem, findsNothing);
      await unmount(tester);
    });
  });

  group('focus after a removal', () {
    setUp(() {
      server.comments.addAll(const [
        TestComment('c_ann', _trailId, 'actor-ann', 'Comment by ann'),
        TestComment('c_bob', _trailId, 'actor-bob', 'Comment by bob'),
        TestComment('c_me', _trailId, 'actor-me', 'Comment by me'),
        TestComment('c_eve', _trailId, 'actor-eve', 'Comment by eve'),
      ]);
    });

    testWidgets('moves to the trigger that took the place of the removed one', (
      tester,
    ) async {
      server.comments.removeWhere((c) => c.id == 'c_me');
      await pump(tester);

      await blockVia(tester, comment('@bob@other.example'));

      expect(
        triggerNode(tester, comment('@eve@third.example'))!.hasPrimaryFocus,
        isTrue,
      );
      await unmount(tester);
    });

    testWidgets('skips an own comment, which has no trigger', (tester) async {
      await pump(tester);

      await blockVia(tester, comment('@bob@other.example'));

      expect(
        triggerNode(tester, comment('@eve@third.example'))!.hasPrimaryFocus,
        isTrue,
      );
      await unmount(tester);
    });

    testWidgets('moves to the previous trigger when none follows', (
      tester,
    ) async {
      server.comments.removeWhere((c) => c.id == 'c_eve');
      await pump(tester);

      await blockVia(tester, comment('@bob@other.example'));

      expect(triggerNode(tester, comment('@ann'))!.hasPrimaryFocus, isTrue);
      await unmount(tester);
    });

    testWidgets('moves to the tab bar when no trigger is left', (tester) async {
      server.comments.removeWhere((c) => c.id != 'c_bob');
      await pump(tester);

      await blockVia(tester, comment('@bob@other.example'));

      expect(tabBarFocus.hasPrimaryFocus, isTrue);
      await unmount(tester);
    });
  });

  group('ItemFocusNodes', () {
    testWidgets('disposes the node of a removed item after the frame only', (
      tester,
    ) async {
      await tester.pumpWidget(const SizedBox());
      final nodes = ItemFocusNodes();
      final a = nodes.of('a');
      final b = nodes.of('b');
      nodes.keepOnly(['a', 'b']);
      await tester.pump();
      nodes.keepOnly(['a']);

      expect(nodes.ids, {'a', 'b'});
      await tester.pump();

      expect(nodes.ids, {'a'});
      expect(() => b.addListener(() {}), throwsFlutterError);
      a.addListener(() {});
      nodes.dispose();
      expect(() => a.addListener(() {}), throwsFlutterError);
    });

    test('picks the next, then the previous, then nothing', () {
      bool all(String id) => true;
      expect(
        focusTargetAfterRemoval(
          ['a', 'b', 'c'],
          1,
          ['a', 'c'],
          hasTrigger: all,
        ),
        'c',
      );
      expect(
        focusTargetAfterRemoval(
          ['a', 'b', 'c'],
          2,
          ['a', 'b'],
          hasTrigger: all,
        ),
        'b',
      );
      expect(
        focusTargetAfterRemoval(['a', 'b'], 0, <String>[], hasTrigger: all),
        isNull,
      );
      expect(
        focusTargetAfterRemoval(
          ['a', 'b', 'c'],
          1,
          ['a', 'c'],
          hasTrigger: (id) => id == 'a',
        ),
        'a',
      );
    });

    test('counts earlier items that were removed as well', () {
      expect(
        focusTargetAfterRemoval(
          ['a', 'b', 'c', 'd'],
          1,
          ['c', 'd'],
          hasTrigger: (id) => true,
        ),
        'c',
      );
    });
  });
}
