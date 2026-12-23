// A small screen built on the mixin, with the real block set and a fake
// server. Only what loads the content is the test's own.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/moderation/blocked_content_state.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/moderation/blocked_reveal_bar.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

import '../../provider/moderation/moderation_test_server.dart';

UserEntity _user(String id) => UserEntity(
  id: id,
  collectionId: 'users',
  collectionName: 'users',
  actorId: 'actor-$id',
  username: 'tester',
  preferredUsername: 'tester',
  email: 'tester@example.com',
  iri: 'https://example.test/u/tester',
  serverUrl: 'https://example.test',
  created: DateTime(2024),
  updated: DateTime(2024),
);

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

const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  domain: 'other.example',
);

DioException _status(int code) {
  final options = RequestOptions(path: '/content');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: options, statusCode: code),
  );
}

DioException _connection() => DioException.connectionError(
  requestOptions: RequestOptions(path: '/content'),
  reason: 'offline',
);

class _Host extends ConsumerStatefulWidget {
  const _Host({required this.load, this.blockId});

  final Future<String> Function() load;

  /// The block the screen's record names, passed on by every unblock.
  final String? blockId;

  @override
  ConsumerState<_Host> createState() => _HostState();
}

class _HostState extends ConsumerState<_Host> with BlockedContentState<_Host> {
  String? loaded;
  int cleared = 0;

  @override
  void clearRevealed() {
    cleared++;
    loaded = null;
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.blockId != null
        ? (isRevealed ? BlockedView.content : BlockedView.notice)
        : showsBlockedNotice(
            blocks: ref.watch(blockedUsersProvider),
            authorId: _bob.id,
            ownActorId: 'actor-user-me',
            isRevealed: isRevealed,
          );
    return Scaffold(
      body: switch (view) {
        BlockedView.waiting => const Center(child: Text('waiting')),
        BlockedView.notice => BlockedNotice(
          kind: BlockedContentKind.list,
          acct: _bob.handle,
          isUnblocking: isUnblocking,
          titleFocusNode: noticeFocus,
          showAnywayFocusNode: showAnywayFocus,
          isRevealing: isRevealing,
          hasRevealError: hasRevealError,
          isUnavailable: isUnavailable,
          onUnblock: () => unblock(
            actorId: _bob.id,
            acct: _bob.handle,
            blockId: widget.blockId,
          ),
          onShowAnyway: () => reveal(
            widget.load,
            actorId: _bob.id,
            onLoaded: (value) => loaded = value,
          ),
        ),
        BlockedView.content => ListView(
          children: [
            if (isRevealed)
              BlockedRevealBar(
                isUnblocking: isUnblocking,
                onHide: hideAgain,
                onUnblock: () => unblock(
                  actorId: _bob.id,
                  acct: _bob.handle,
                  blockId: widget.blockId,
                ),
              ),
            Focus(focusNode: headingFocus, child: const Text('Heading')),
            Text(loaded ?? 'ordinary content'),
          ],
        ),
      },
    );
  }
}

void main() {
  late ModerationTestServer server;
  late Completer<String> answer;
  late int loads;

  setUp(() {
    server = ModerationTestServer()..addActor(_bob);
    server.blockFor('user-me', 'actor-bob');
    loads = 0;
  });

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Size size = const Size(800, 1600),
    double textScale = 1.0,
    String? blockId,
    bool settable = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    // Made here so it belongs to the test's zone, which the test clock drives.
    answer = Completer<String>();
    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_SwitchableAuth.new),
          if (settable)
            blockedUsersProvider.overrideWith(SettableBlockedUsers.new),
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
            blockId: blockId,
            load: () {
              loads++;
              return answer.future;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(_Host)));
  }

  _HostState hostState(WidgetTester tester) =>
      tester.state<_HostState>(find.byType(_Host));

  Finder showAnyway() => find.widgetWithText(TextButton, 'Show anyway');

  Finder inNotice(String text) => find.descendant(
    of: find.byType(BlockedNotice),
    matching: find.text(text),
  );

  Future<void> refresh(WidgetTester tester, ProviderContainer container) async {
    final done = container.read(blockedUsersProvider.notifier).refresh();
    await tester.pumpAndSettle();
    await done;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  Future<void> tapShowAnyway(WidgetTester tester) async {
    await tester.tap(showAnyway());
    await tester.pump();
  }

  testWidgets('the notice offers Show anyway and loads nothing by itself', (
    tester,
  ) async {
    await pump(tester);

    expect(find.byType(BlockedNotice), findsOneWidget);
    expect(showAnyway(), findsOneWidget);
    expect(
      find.text('This list was created by a user you blocked.'),
      findsOneWidget,
    );
    expect(loads, 0);
    await unmount(tester);
  });

  testWidgets('Show anyway disables itself while loading, then shows the bar '
      'and the content', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);

    await tapShowAnyway(tester);

    expect(tester.widget<TextButton>(showAnyway()).onPressed, isNull);
    expect(find.bySemanticsLabel('Loading content'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(BlockedNotice), findsOneWidget);

    answer.complete('revealed content');
    await tester.pumpAndSettle();

    expect(find.byType(BlockedNotice), findsNothing);
    expect(find.byType(BlockedRevealBar), findsOneWidget);
    expect(find.text('revealed content'), findsOneWidget);
    expect(
      find.textContaining('Summit logs and counts are not included'),
      findsOne,
    );
    expect(loads, 1);
    semantics.dispose();
    await unmount(tester);
  });

  testWidgets('a second tap while loading sends nothing more', (tester) async {
    await pump(tester);

    await tapShowAnyway(tester);
    await tester.tap(showAnyway(), warnIfMissed: false);
    await tester.pump();

    expect(loads, 1);
    answer.complete('x');
    await tester.pumpAndSettle();
    await unmount(tester);
  });

  for (final failure in <String, DioException>{
    'a 500': _status(500),
    'a connection error': _connection(),
  }.entries) {
    testWidgets('${failure.key} shows the retry line and keeps the button', (
      tester,
    ) async {
      await pump(tester);

      await tapShowAnyway(tester);
      answer.completeError(failure.value);
      await tester.pumpAndSettle();

      expect(
        inNotice('The content could not be loaded. Please try again.'),
        findsOneWidget,
      );
      expect(tester.widget<TextButton>(showAnyway()).onPressed, isNotNull);
      expect(inNotice('Unblock user'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus,
        hostState(tester).showAnywayFocus,
      );
      expect(hostState(tester).cleared, greaterThan(0));

      answer = Completer<String>();
      await tapShowAnyway(tester);
      expect(
        inNotice('The content could not be loaded. Please try again.'),
        findsNothing,
        reason: 'a new try starts without the old line',
      );
      answer.complete('second try');
      await tester.pumpAndSettle();
      expect(find.text('second try'), findsOneWidget);
      await unmount(tester);
    });
  }

  for (final code in [403, 404]) {
    testWidgets('a $code removes Show anyway and keeps Unblock user', (
      tester,
    ) async {
      await pump(tester);

      await tapShowAnyway(tester);
      answer.completeError(_status(code));
      await tester.pumpAndSettle();

      expect(
        inNotice(
          'This content is no longer available. It may have been deleted, or '
          'a share from this user ended when you blocked them.',
        ),
        findsOneWidget,
      );
      expect(showAnyway(), findsNothing);
      expect(inNotice('Unblock user'), findsOneWidget);
      await unmount(tester);
    });
  }

  testWidgets(
    'Hide content again returns to the notice and drops the content',
    (tester) async {
      await pump(tester);
      await tapShowAnyway(tester);
      answer.complete('revealed content');
      await tester.pumpAndSettle();
      final clearedBefore = hostState(tester).cleared;

      await tester.tap(find.text('Hide content again'));
      await tester.pumpAndSettle();

      expect(find.byType(BlockedNotice), findsOneWidget);
      expect(find.byType(BlockedRevealBar), findsNothing);
      expect(find.text('revealed content'), findsNothing);
      expect(hostState(tester).cleared, greaterThan(clearedBefore));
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
    },
  );

  testWidgets('an answer that arrives after Hide content again is ignored', (
    tester,
  ) async {
    await pump(tester);
    await tapShowAnyway(tester);

    hostState(tester).hideAgain();
    await tester.pump();
    expect(tester.widget<TextButton>(showAnyway()).onPressed, isNotNull);

    answer.complete('late content');
    await tester.pumpAndSettle();

    expect(find.byType(BlockedNotice), findsOneWidget);
    expect(find.byType(BlockedRevealBar), findsNothing);
    expect(find.text('late content'), findsNothing);
    expect(hostState(tester).loaded, isNull);
    await unmount(tester);
  });

  testWidgets('Unblock user while loading ends in content without the bar', (
    tester,
  ) async {
    await pump(tester);
    await tapShowAnyway(tester);

    await tester.tap(inNotice('Unblock user'));
    await tester.pumpAndSettle();

    expect(find.byType(BlockedNotice), findsNothing);
    expect(find.byType(BlockedRevealBar), findsNothing);
    expect(find.text('ordinary content'), findsOneWidget);

    answer.complete('late content');
    await tester.pumpAndSettle();

    expect(find.byType(BlockedRevealBar), findsNothing);
    expect(find.text('late content'), findsNothing);
    expect(find.text('ordinary content'), findsOneWidget);
    expect(hostState(tester).isRevealed, isFalse);
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(
      find.descendant(
        of: find.byElementPredicate((e) => e == focused),
        matching: find.text('Heading'),
      ),
      findsOneWidget,
    );
    await unmount(tester);
  });

  testWidgets('Unblock user on the bar ends the reveal', (tester) async {
    await pump(tester);
    await tapShowAnyway(tester);
    answer.complete('revealed content');
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(BlockedRevealBar),
        matching: find.text('Unblock user'),
      ),
    );
    await tester.pumpAndSettle();

    expect(server.requestsOf('DELETE', '/block/'), hasLength(1));
    expect(find.byType(BlockedRevealBar), findsNothing);
    expect(find.text('ordinary content'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a reloaded record without a block ends the reveal', (
    tester,
  ) async {
    final container = await pump(tester);
    await tapShowAnyway(tester);
    answer.complete('revealed content');
    await tester.pumpAndSettle();
    expect(find.byType(BlockedRevealBar), findsOneWidget);

    server.unblockFor('user-me', 'actor-bob');
    await refresh(tester, container);
    hostState(tester).endRevealIfUnblocked(null);
    await tester.pumpAndSettle();

    expect(find.byType(BlockedRevealBar), findsNothing);
    expect(find.text('ordinary content'), findsOneWidget);
    expect(hostState(tester).isRevealed, isFalse);
    expect(hostState(tester).cleared, 1);
    await unmount(tester);
  });

  testWidgets('a reloaded record that still has the block keeps the reveal', (
    tester,
  ) async {
    await pump(tester);
    await tapShowAnyway(tester);
    answer.complete('revealed content');
    await tester.pumpAndSettle();

    hostState(tester).endRevealIfUnblocked(
      ViewerBlock(id: 'blk000000000001', created: '2026-12-01 00:00:00.000Z'),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BlockedRevealBar), findsOneWidget);
    expect(hostState(tester).isRevealed, isTrue);
    expect(hostState(tester).cleared, 0);
    await unmount(tester);
  });

  testWidgets('a reloaded record without a block ends a reveal that still '
      'loads', (tester) async {
    await pump(tester);
    await tapShowAnyway(tester);

    server.unblockFor('user-me', 'actor-bob');
    hostState(tester).endRevealIfUnblocked(null);
    await tester.pumpAndSettle();

    answer.complete('late content');
    await tester.pumpAndSettle();
    expect(find.byType(BlockedRevealBar), findsNothing);
    expect(find.text('late content'), findsNothing);
    expect(hostState(tester).isRevealing, isFalse);
    await unmount(tester);
  });

  testWidgets('a record without a block changes nothing while nothing is '
      'revealed', (tester) async {
    await pump(tester);

    hostState(tester).endRevealIfUnblocked(null);
    await tester.pumpAndSettle();

    expect(hostState(tester).cleared, 0);
    expect(find.byType(BlockedNotice), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the block set losing the user does not end a reveal by itself', (
    tester,
  ) async {
    final container = await pump(tester);
    await tapShowAnyway(tester);
    answer.complete('revealed content');
    await tester.pumpAndSettle();

    server.unblockFor('user-me', 'actor-bob');
    await refresh(tester, container);

    expect(hostState(tester).isRevealed, isTrue);
    await unmount(tester);
  });

  testWidgets('the reveal ends when the signed-in account changes', (
    tester,
  ) async {
    final container = await pump(tester);
    await tapShowAnyway(tester);
    answer.complete('revealed content');
    await tester.pumpAndSettle();
    expect(find.byType(BlockedRevealBar), findsOneWidget);

    (container.read(authProvider.notifier) as _SwitchableAuth).switchTo(
      'user-other',
    );
    await tester.pumpAndSettle();

    expect(hostState(tester).isRevealed, isFalse);
    expect(find.byType(BlockedRevealBar), findsNothing);
    await unmount(tester);
  });

  testWidgets('Unblock user deletes the block the record names', (
    tester,
  ) async {
    await pump(tester, blockId: 'blk000000000001', settable: true);
    expect(find.byType(BlockedNotice), findsOneWidget);

    await tester.tap(inNotice('Unblock user'));
    await tester.pumpAndSettle();

    expect(server.requestsOf('DELETE', '/block/'), hasLength(1));
    expect(
      server.requestsOf('DELETE', '/block/').single.path,
      '/block/blk000000000001',
    );
    await unmount(tester);
  });

  testWidgets('Unblock user on a block that is already gone counts as done', (
    tester,
  ) async {
    await pump(tester, blockId: 'blk000000000001', settable: true);
    server.respondWith('DELETE', '/block/', 404);

    final done = hostState(tester).unblock(
      actorId: 'actor-bob',
      acct: _bob.handle,
      blockId: 'blk000000000001',
    );
    await tester.pumpAndSettle();

    expect(await done, isTrue);
    expect(hostState(tester).isUnblocking, isFalse);
    await unmount(tester);
  });

  testWidgets('an answer after the account changed shows nothing', (
    tester,
  ) async {
    final container = await pump(tester);
    await tapShowAnyway(tester);

    (container.read(authProvider.notifier) as _SwitchableAuth).switchTo(
      'user-other',
    );
    await tester.pumpAndSettle();
    answer.complete('late content');
    await tester.pumpAndSettle();

    expect(find.byType(BlockedRevealBar), findsNothing);
    expect(find.text('late content'), findsNothing);
    expect(hostState(tester).isRevealed, isFalse);
    expect(hostState(tester).isRevealing, isFalse);
    await unmount(tester);
  });

  testWidgets('an answer after the screen was closed changes nothing', (
    tester,
  ) async {
    await pump(tester);
    await tapShowAnyway(tester);
    final cleared = hostState(tester);

    await unmount(tester);
    answer.complete('late content');
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(cleared.mounted, isFalse);
  });

  testWidgets('opening the screen again shows the notice', (tester) async {
    await pump(tester);
    await tapShowAnyway(tester);
    answer.complete('revealed content');
    await tester.pumpAndSettle();
    expect(find.byType(BlockedRevealBar), findsOneWidget);
    await unmount(tester);

    answer = Completer<String>();
    await pump(tester);
    expect(find.byType(BlockedNotice), findsOneWidget);
    expect(find.byType(BlockedRevealBar), findsNothing);
    await unmount(tester);
  });

  testWidgets('notice and bar with a long handle at 320 dp and 200 percent '
      'text do not overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 1600);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                BlockedNotice(
                  kind: BlockedContentKind.list,
                  acct: '@${'a' * 60}@other.example',
                  onUnblock: () {},
                  onShowAnyway: () {},
                  hasRevealError: true,
                ),
                BlockedRevealBar(onHide: () {}, onUnblock: () {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(BlockedRevealBar), findsOneWidget);
    await unmount(tester);
  });
}
