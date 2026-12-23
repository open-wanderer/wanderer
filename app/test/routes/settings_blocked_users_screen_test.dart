import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/settings/settings_offline_banner.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_list_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/routes/settings_blocked_users_screen.dart';
import 'package:wanderer/util/format.dart';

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

/// A connection the test switches by hand. Asking for a fresh probe returns
/// [reachable] and counts the ask.
class _Connection extends OnlineStatus {
  _Connection(this._initial);

  final bool _initial;
  bool reachable = false;
  int probes = 0;

  @override
  bool build() => _initial;

  void set(bool online) => state = online;

  @override
  Future<bool> refresh() async {
    probes++;
    state = reachable;
    return reachable;
  }
}

const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  username: 'Bob Remote',
  domain: 'other.example',
);
const _carol = TestActor(
  id: 'actor-carol',
  preferredUsername: 'carol',
  username: 'Carol',
  domain: 'third.example',
);
const _dave = TestActor(
  id: 'actor-dave',
  preferredUsername: 'dave',
  username: 'Dave',
);
const _erin = TestActor(
  id: 'actor-erin',
  preferredUsername: 'erin',
  username: 'Erin',
);

const _bobCreated = '2026-12-01 23:30:00.000Z';

const _emptyTitle = 'You have not blocked anyone';
const _loadError = 'Your blocked users could not be loaded. Try again.';
const _pageError = 'More users could not be loaded.';

final _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4'
  '2mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// Pumps for a while instead of waiting for the frames to stop: a list with
/// another page shows a spinner that never stops animating.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late ModerationTestServer server;

  setUp(() {
    debugAvatarImageProviderFactory = (_) => MemoryImage(_pixel);
    server = ModerationTestServer()
      ..addActor(_bob)
      ..addActor(_carol)
      ..addActor(_dave);
  });
  tearDown(() => debugAvatarImageProviderFactory = null);

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    double width = 800,
    double height = 1600,
    double textScale = 1.0,

    /// The width the screen reports to the layout rule, when it is not the
    /// width of the test view. The test font is wider than the real one, so
    /// a view as narrow as the rule's limit would squeeze the text.
    double? reportedWidth,
    bool online = true,
    _Connection? connection,
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final dio = Dio(BaseOptions(baseUrl: 'https://example.test/api/v1'))
      ..httpClientAdapter = server;
    final router = GoRouter(
      initialLocation: '/blocked',
      routes: [
        GoRoute(
          path: '/blocked',
          builder: (context, state) => const SettingsBlockedUsersScreen(),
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
          onlineStatusProvider.overrideWith(
            () => connection ?? _Connection(online),
          ),
          ...overrides,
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
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              size: reportedWidth == null ? null : Size(reportedWidth, height),
            ),
            child: child!,
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    await settle(tester);
    return container;
  }

  /// The three blocks of the basic cases, oldest first.
  void blockThree() {
    server.blockFor('user-me', _bob.id, created: _bobCreated);
    server.blockFor('user-me', _carol.id, created: '2026-12-05 10:00:00.000Z');
    server.blockFor('user-me', _dave.id, created: '2026-12-08 10:00:00.000Z');
  }

  Finder unblockButton(String acct) => find.byWidgetPredicate(
    (w) =>
        w is OutlinedButton &&
        w.child is Text &&
        (w.child! as Text).semanticsLabel == 'Unblock user $acct',
  );

  bool hasFocus(WidgetTester tester, Finder button) =>
      tester.widget<OutlinedButton>(button).focusNode!.hasFocus;

  List<String> toastTexts(ProviderContainer container) => [
    for (final t in container.read(toastProvider)) t.text,
  ];

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  Future<void> scrollToEnd(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -4000));
      await settle(tester);
    }
  }

  group('rows', () {
    testWidgets('show the name, the handle and the block date', (tester) async {
      blockThree();
      await pump(tester);

      expect(find.text('Bob Remote'), findsOneWidget);
      expect(find.text('@bob@other.example'), findsOneWidget);
      final local = DateTime.parse('2026-12-01T23:30:00.000Z').toLocal();
      expect(
        find.text('Blocked on ${dateFormatYMMMMd('en').format(local)}'),
        findsOneWidget,
      );
      expect(find.text('@dave'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('are ordered by block date, newest first', (tester) async {
      blockThree();
      await pump(tester);

      double top(String name) => tester.getTopLeft(find.text(name)).dy;
      expect(top('Dave'), lessThan(top('Carol')));
      expect(top('Carol'), lessThan(top('Bob Remote')));
      await unmount(tester);
    });

    testWidgets('name the person on the button for screen readers', (
      tester,
    ) async {
      blockThree();
      final semantics = tester.ensureSemantics();
      await pump(tester);

      expect(
        find.bySemanticsLabel('Unblock user @bob@other.example'),
        findsOneWidget,
      );
      semantics.dispose();
      await unmount(tester);
    });

    testWidgets('open the profile when tapped', (tester) async {
      blockThree();
      await pump(tester);

      await tester.tap(find.text('Bob Remote'));
      await settle(tester);

      expect(find.text('profile @bob@other.example'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('of a suspended user are listed and can be unblocked', (
      tester,
    ) async {
      server.addActor(
        const TestActor(
          id: 'actor-sus',
          preferredUsername: 'sus',
          domain: 'gone.example',
          suspended: true,
        ),
      );
      server.blockFor('user-me', 'actor-sus');
      final container = await pump(tester);

      expect(find.text('@sus@gone.example'), findsWidgets);

      await tester.tap(unblockButton('@sus@gone.example'));
      await settle(tester);

      expect(find.text(_emptyTitle), findsOneWidget);
      expect(toastTexts(container), ['Unblocked @sus@gone.example.']);
      await unmount(tester);
    });

    testWidgets('without a handle are left out', (tester) async {
      blockThree();
      server.blockFor('user-me', 'actor-unknown');
      await pump(tester);

      expect(find.byType(OutlinedButton), findsNWidgets(3));
      await unmount(tester);
    });

    testWidgets('are introduced by what blocking does', (tester) async {
      blockThree();
      await pump(tester);

      expect(
        find.text(
          'You do not see content from users you block. They are not told, '
          'and they can still see your public content.',
        ),
        findsOneWidget,
      );
      await unmount(tester);
    });
  });

  group('unblocking', () {
    testWidgets('shows a spinner in that button only, then removes the row', (
      tester,
    ) async {
      blockThree();
      final container = await pump(tester);
      final release = server.hold('DELETE', '/block/');

      await tester.tap(unblockButton('@bob@other.example'));
      await tester.pump(const Duration(milliseconds: 50));

      final busy = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.byType(CircularProgressIndicator),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(busy.onPressed, isNull);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.widget<OutlinedButton>(unblockButton('@dave')).onPressed,
        isNotNull,
      );

      release.complete();
      await settle(tester);

      expect(find.text('Bob Remote'), findsNothing);
      expect(find.text('Carol'), findsOneWidget);
      expect(toastTexts(container), ['Unblocked @bob@other.example.']);
      expect(server.blockedBy('user-me'), isNot(contains(_bob.id)));
      await unmount(tester);
    });

    testWidgets('moves focus to the button of the next row', (tester) async {
      blockThree();
      await pump(tester);

      await tester.tap(unblockButton('@carol@third.example'));
      await settle(tester);

      expect(find.text('Carol'), findsNothing);
      expect(hasFocus(tester, unblockButton('@bob@other.example')), isTrue);
      await unmount(tester);
    });

    testWidgets('moves focus to the previous row after the last one', (
      tester,
    ) async {
      blockThree();
      await pump(tester);

      await tester.tap(unblockButton('@bob@other.example'));
      await settle(tester);

      expect(hasFocus(tester, unblockButton('@carol@third.example')), isTrue);
      await unmount(tester);
    });

    testWidgets('after the only row shows the empty state without a request', (
      tester,
    ) async {
      server.blockFor('user-me', _bob.id);
      await pump(tester);
      final reads = server.requestsOf('GET', '/block').length;

      await tester.tap(unblockButton('@bob@other.example'));
      await settle(tester);

      expect(find.text(_emptyTitle), findsOneWidget);
      expect(server.requestsOf('GET', '/block').length, reads);
      expect(Focus.of(tester.element(find.text(_emptyTitle))).hasFocus, isTrue);
      await unmount(tester);
    });

    testWidgets('that fails keeps the row and shows the error', (tester) async {
      blockThree();
      final container = await pump(tester);
      server.respondWith('DELETE', '/block/', 500);

      await tester.tap(unblockButton('@bob@other.example'));
      await settle(tester);

      expect(find.text('Bob Remote'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(unblockButton('@bob@other.example'))
            .onPressed,
        isNotNull,
      );
      expect(toastTexts(container), [
        'The user could not be unblocked. Please try again.',
      ]);
      await unmount(tester);
    });

    testWidgets('raises the refresh signal and keeps the loaded rows', (
      tester,
    ) async {
      blockThree();
      final container = await pump(tester);
      final reads = server.requestsOf('GET', '/block').length;
      final signal = container.read(contentRefreshProvider);

      await tester.tap(unblockButton('@bob@other.example'));
      await settle(tester);

      expect(container.read(contentRefreshProvider), signal + 1);
      expect(server.requestsOf('GET', '/block'), hasLength(reads));
      expect(find.text('Bob Remote'), findsNothing);
      expect(find.text('Carol'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('load again when a block was made elsewhere', (tester) async {
      blockThree();
      final container = await pump(tester);
      expect(find.text('Erin'), findsNothing);

      server
        ..addActor(_erin)
        ..blockFor('user-me', _erin.id, created: '2026-12-09 10:00:00.000Z');
      container.read(contentRefreshProvider.notifier).reload();
      await settle(tester);

      expect(find.text('Erin'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('states', () {
    testWidgets('show skeleton rows while the first page loads', (
      tester,
    ) async {
      blockThree();
      final release = server.hold('GET', '/block');
      await pump(tester);

      expect(find.byType(OutlinedButton), findsNWidgets(6));
      expect(
        find.byWidgetPredicate((w) => w is Skeletonizer && w.enabled),
        findsOneWidget,
      );
      expect(find.text('Bob Remote'), findsNothing);

      release.complete();
      await settle(tester);
      expect(find.text('Bob Remote'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('explain where to block someone when there is no block', (
      tester,
    ) async {
      await pump(tester);

      expect(find.text(_emptyTitle), findsOneWidget);
      expect(
        find.text(
          'To block someone, open the actions menu on their profile or on '
          'anything they posted, and choose Block user.',
        ),
        findsOneWidget,
      );
      await unmount(tester);
    });

    testWidgets('show a message and a way to retry when the first page fails', (
      tester,
    ) async {
      blockThree();
      server.respondWith('GET', '/block', 500);
      await pump(tester);

      expect(find.text(_loadError), findsOneWidget);
      expect(find.textContaining('DioException'), findsNothing);
      expect(find.textContaining('500'), findsNothing);

      server.clearOverrides();
      await tester.tap(find.text('Try again'));
      await settle(tester);

      expect(find.text('Dave'), findsOneWidget);
      expect(find.text(_loadError), findsNothing);
      await unmount(tester);
    });

    testWidgets('keep the rows when a later page fails and offer to retry', (
      tester,
    ) async {
      server.seedBlocks('user-me', 35);
      await pump(tester, height: 800);

      server.respondWith('GET', '/block', 500);
      await scrollToEnd(tester);

      expect(find.text(_pageError), findsOneWidget);
      expect(find.text('@seed5@seed.example'), findsOneWidget);
      expect(find.text('@seed0@seed.example'), findsNothing);

      server.clearOverrides();
      await tester.tap(find.text('Try again'));
      await settle(tester);
      await scrollToEnd(tester);

      expect(find.text(_pageError), findsNothing);
      expect(find.text('@seed0@seed.example'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('load page by page while scrolling', (tester) async {
      server.seedBlocks('user-me', 65);
      await pump(tester, height: 800);

      expect(server.requestsOf('GET', '/block').where(_listRead), hasLength(1));
      expect(find.text('@seed0@seed.example'), findsNothing);

      await scrollToEnd(tester);

      expect(find.text('@seed0@seed.example'), findsOneWidget);
      expect(server.requestsOf('GET', '/block').where(_listRead), hasLength(3));
      await unmount(tester);
    });

    testWidgets('show a spinner under the last row while a page loads', (
      tester,
    ) async {
      server.seedBlocks('user-me', 35);
      await pump(tester, height: 800);
      final release = server.hold('GET', '/block');

      await scrollToEnd(tester);

      final spinner = find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == 24 && w.height == 24,
        ),
        matching: find.byType(CircularProgressIndicator),
      );
      expect(spinner, findsOneWidget);
      release.complete();
      await settle(tester);
      expect(spinner, findsNothing);
      await unmount(tester);
    });

    testWidgets('load on when the first page does not fill the screen', (
      tester,
    ) async {
      server.seedBlocks('user-me', 35);
      await pump(tester, height: 4000);

      expect(find.text('@seed0@seed.example'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('show an error and no spinner when the rows are gone and the '
        'next page fails', (tester) async {
      server.seedBlocks('user-me', 31);
      final container = await pump(tester, height: 800);
      final ids = container
          .read(blockedUsersListProvider)
          .value!
          .users
          .map((u) => u.actorId)
          .toSet();
      expect(ids, hasLength(30));

      server.respondWith('GET', '/block', 500);
      container.read(blockedUsersListProvider.notifier).remove(ids);
      await settle(tester);

      expect(find.text(_loadError), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      server.clearOverrides();
      await tester.tap(find.text('Try again'));
      await settle(tester);

      expect(find.text('@seed0@seed.example'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('offline with nothing loaded ask for the connection first', (
      tester,
    ) async {
      blockThree();
      server.respondWith('GET', '/block', 500);
      final connection = _Connection(false);
      await pump(tester, connection: connection);

      expect(find.text("You're offline"), findsOneWidget);
      expect(
        find.text('Connect to the internet to see the users you blocked.'),
        findsOneWidget,
      );
      server.clearOverrides();
      final reads = server.requestsOf('GET', '/block').length;

      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(connection.probes, 1);
      expect(server.requestsOf('GET', '/block').length, reads);
      expect(find.text("You're offline"), findsOneWidget);

      connection.reachable = true;
      await tester.tap(find.text('Try again'));
      await settle(tester);

      expect(connection.probes, 2);
      expect(find.text('Dave'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('offline with rows keep them under the banner', (tester) async {
      blockThree();
      final connection = _Connection(true);
      final container = await pump(tester, connection: connection);
      connection.set(false);
      await settle(tester);

      expect(find.text('Dave'), findsOneWidget);
      expect(find.byType(OutlinedButton), findsNWidgets(3));
      expect(find.byType(SettingsOfflineBanner), findsOneWidget);

      await tester.tap(find.text('Bob Remote'));
      await settle(tester);
      expect(find.text('profile @bob@other.example'), findsNothing);

      await tester.tap(unblockButton('@bob@other.example'));
      await settle(tester);

      expect(server.requestsOf('DELETE', '/block/'), isEmpty);
      expect(find.text('Bob Remote'), findsOneWidget);
      expect(toastTexts(container), hasLength(1));
      await unmount(tester);
    });
  });

  group('layout', () {
    Future<void> expectStacked(
      WidgetTester tester, {
      required bool stacked,
    }) async {
      final handleBottom = tester
          .getBottomLeft(find.text('@bob@other.example'))
          .dy;
      final buttonTop = tester
          .getTopLeft(unblockButton('@bob@other.example'))
          .dy;
      if (stacked) {
        expect(buttonTop, greaterThanOrEqualTo(handleBottom));
      } else {
        expect(buttonTop, lessThan(handleBottom));
      }
    }

    testWidgets('keep the button beside the text on a wide screen', (
      tester,
    ) async {
      blockThree();
      await pump(tester, reportedWidth: 360, textScale: 1.3);

      await expectStacked(tester, stacked: false);
      await unmount(tester);
    });

    testWidgets('move the button below the text on a narrow screen', (
      tester,
    ) async {
      blockThree();
      await pump(tester, reportedWidth: 359);

      await expectStacked(tester, stacked: true);
      await unmount(tester);
    });

    testWidgets('move the button below the text for large text', (
      tester,
    ) async {
      blockThree();
      await pump(tester, width: 800, textScale: 1.31);

      await expectStacked(tester, stacked: true);
      await unmount(tester);
    });

    testWidgets('do not overflow with a long handle and the largest text', (
      tester,
    ) async {
      final long = 'a' * 60;
      server.addActor(
        TestActor(
          id: 'actor-long',
          preferredUsername: long,
          username: 'b' * 60,
          domain: 'very-long-domain.example',
        ),
      );
      server.blockFor('user-me', 'actor-long');
      blockThree();
      await pump(tester, width: 320, height: 2400, textScale: 2.0);

      expect(tester.takeException(), isNull);
      expect(find.textContaining(long), findsWidgets);
      await unmount(tester);
    });
  });
}

bool _listRead(LoggedRequest r) => r.query['perPage'] == '30';
