// A suspended account and its content on the profile, trail and list screens,
// answered by the fake server in the shapes the real one uses.

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:objectbox/objectbox.dart';
import 'package:wanderer/components/base/wanderer_empty_state.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/moderation/unavailable_content.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/routes/list_detail_screen.dart';
import 'package:wanderer/routes/profile_screen.dart';
import 'package:wanderer/routes/trail_detail_screen.dart';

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

class _StubLibrary extends TrailLibraryNotifier {
  @override
  List<Trail> build() => const [];
}

/// The trail provider without the device store: it asks the server, and when
/// that fails it answers with [copy], as the provider does with a downloaded
/// trail.
class _TrailFromServer extends TrailNotifier {
  _TrailFromServer(this._copy);

  final Trail? _copy;

  @override
  FutureOr<Trail> build(String id) async {
    try {
      final response = await ref.watch(apiProvider).get('/trail/$id');
      return Trail.fromJson(response.data as Map<String, dynamic>);
    } catch (_) {
      final copy = _copy;
      if (copy != null) return copy;
      rethrow;
    }
  }
}

const _me = TestActor(id: 'actor-me', preferredUsername: 'tester');
const _sus = TestActor(
  id: 'actor-sus',
  preferredUsername: 'sus',
  domain: 'gone.example',
  suspended: true,
);
const _bob = TestActor(
  id: 'actor-bob',
  preferredUsername: 'bob',
  username: 'Bob Remote',
  domain: 'other.example',
);

const _susHandle = '@sus@gone.example';
const _suspendedTitle = 'This account is suspended';
const _suspendedHint = 'Its profile, trails and lists are not available.';
const _unavailable = 'This content is not available.';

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
      ..addActor(_sus)
      ..addActor(_bob)
      ..trails.addAll(const [
        TestTrail('trail_of_sus', 'actor-sus'),
        TestTrail('trail_of_bob', 'actor-bob'),
      ])
      ..lists.addAll(const [
        TestList('list_of_sus', 'actor-sus', trailIds: ['trail_of_sus']),
        TestList('list_of_bob', 'actor-bob', trailIds: ['trail_of_bob']),
      ]);
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    String location, {
    Size size = const Size(800, 3000),
    double textScale = 1.0,
    Set<String> blocked = const {},
    Trail? deviceCopy,
    List<Override> overrides = const [],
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
      initialLocation: '/start',
      routes: [
        GoRoute(
          path: '/start',
          builder: (context, state) => const Scaffold(body: Text('start')),
        ),
        GoRoute(
          path: '/profile/:handle',
          builder: (context, state) =>
              ProfileScreen(handle: state.pathParameters['handle']),
        ),
        GoRoute(
          path: '/trail/:id',
          builder: (context, state) =>
              TrailDetailScreen(id: state.pathParameters['id']!),
        ),
        GoRoute(
          path: '/list/:id',
          builder: (context, state) =>
              ListDetailScreen(id: state.pathParameters['id']!),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_StubAuth.new),
          unitProvider.overrideWithValue('metric'),
          trailSyncProvider.overrideWith(() => _StubTrailSync()),
          objectBoxProvider.overrideWithValue(_FakeStore()),
          trailLibraryProvider.overrideWith(_StubLibrary.new),
          if (location.startsWith('/trail/'))
            trailProvider(location.substring('/trail/'.length))
                .overrideWith(() => _TrailFromServer(deviceCopy)),
          mapStyleJsonProvider.overrideWith(
            (ref) => Completer<String>().future,
          ),
          blockedUsersProvider.overrideWith(
            () => SettableBlockedUsers(blocked),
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
        ),
      ),
    );
    await tester.pump();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    );
    container.listen(blockedUsersProvider, (_, _) {});
    router.push(location);
    await settle(tester);
    return container;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  group('a suspended profile', () {
    testWidgets('shows the account as suspended with its handle', (
      tester,
    ) async {
      await pump(tester, '/profile/$_susHandle');

      expect(find.text(_suspendedTitle), findsOneWidget);
      expect(find.text(_suspendedHint), findsOneWidget);
      expect(find.text(_susHandle), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is FaIcon &&
              w.icon?.codePoint == FontAwesomeIcons.userSlash.codePoint,
        ),
        findsOneWidget,
      );
      expect(find.byType(WandererError), findsNothing);
      await unmount(tester);
    });

    testWidgets('names the account by the handle the server sends', (
      tester,
    ) async {
      server.respondWith('GET', '/profile/@alias', 200, {
        'profile': {'suspended': true},
        'actor': _sus.toJson(),
      });
      await pump(tester, '/profile/@alias');

      expect(find.text(_susHandle), findsOneWidget);
      expect(find.text('@alias'), findsNothing);
      await unmount(tester);
    });

    testWidgets('has the handle above the title, no menu and no follow', (
      tester,
    ) async {
      await pump(tester, '/profile/$_susHandle');

      expect(
        tester.getTopLeft(find.text(_susHandle)).dy,
        lessThan(tester.getTopLeft(find.text(_suspendedTitle)).dy),
      );
      expect(find.byType(PopupMenuButton), findsNothing);
      expect(find.text('Follow'), findsNothing);
      expect(find.byType(BackButton), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('goes back from the back button', (tester) async {
      await pump(tester, '/profile/$_susHandle');

      await tester.tap(find.byType(BackButton));
      await settle(tester);

      expect(find.text('start'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('is requested once and not again by the retry rule', (
      tester,
    ) async {
      await pump(tester, '/profile/$_susHandle');
      await tester.pump(const Duration(seconds: 5));

      expect(server.requestsOf('GET', '/profile/@sus'), hasLength(1));
      await unmount(tester);
    });

    testWidgets('shows the suspended state, not the notice, when blocked', (
      tester,
    ) async {
      await pump(tester, '/profile/$_susHandle', blocked: {'actor-sus'});

      expect(find.text(_suspendedTitle), findsOneWidget);
      expect(find.byType(BlockedNotice), findsNothing);
      await unmount(tester);
    });

    testWidgets('keeps the ordinary profile for an account that is not '
        'suspended', (tester) async {
      await pump(tester, '/profile/@bob@other.example');

      expect(find.text(_suspendedTitle), findsNothing);
      expect(find.text('Bob Remote'), findsWidgets);
      await unmount(tester);
    });

    testWidgets('ends in the ordinary error when the answer is unreadable', (
      tester,
    ) async {
      server.respondWith('GET', '/profile/@bob', 200, {
        'profile': {'suspended': false},
        'actor': {'id': 'actor-bob'},
      });
      await pump(tester, '/profile/@bob@other.example');
      await tester.pump(const Duration(seconds: 5));

      expect(find.byType(WandererError), findsOneWidget);
      expect(find.text(_suspendedTitle), findsNothing);
      await unmount(tester);
    });

    testWidgets('fits at 320 dp with the largest text and a long handle', (
      tester,
    ) async {
      final long = 'a' * 60;
      server.addActor(
        TestActor(
          id: 'actor-long',
          preferredUsername: long,
          domain: 'gone.example',
          suspended: true,
        ),
      );
      await pump(
        tester,
        '/profile/@$long@gone.example',
        size: const Size(320, 568),
        textScale: 2.0,
      );

      expect(find.text(_suspendedTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  });

  group('the retry rule of the profile', () {
    final error = DioException(requestOptions: RequestOptions());

    test('gives up on a suspended account at once', () {
      expect(profileRetry(0, const SuspendedProfileException('@a')), isNull);
    });

    test('retries any other error twice', () {
      expect(profileRetry(0, error), const Duration(milliseconds: 400));
      expect(profileRetry(1, error), const Duration(milliseconds: 800));
      expect(profileRetry(2, error), isNull);
    });
  });

  group('suspended content', () {
    testWidgets('of a trail shows that it is not available', (tester) async {
      await pump(tester, '/trail/trail_of_sus');

      expect(find.text(_unavailable), findsOneWidget);
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.byType(WandererError), findsNothing);
      expect(find.text(_suspendedTitle), findsNothing);
      await unmount(tester);
    });

    testWidgets('of a list shows that it is not available', (tester) async {
      await pump(tester, '/list/list_of_sus');

      expect(find.text(_unavailable), findsOneWidget);
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.byType(WandererError), findsNothing);
      await unmount(tester);
    });

    testWidgets('has no body line', (tester) async {
      await pump(tester, '/list/list_of_sus');

      expect(find.text(_suspendedHint), findsNothing);
      expect(
        find.descendant(
          of: find.byType(WandererEmptyState),
          matching: find.byType(Text),
        ),
        findsOneWidget,
      );
      await unmount(tester);
    });

    testWidgets('of a trail with another 403 shows the ordinary error', (
      tester,
    ) async {
      server.respondWith('GET', '/trail/trail_of_bob', 403, {
        'status': 403,
        'message': 'Forbidden',
        'data': {
          'content': {'code': 'private'},
        },
      });
      await pump(tester, '/trail/trail_of_bob');

      expect(find.text(_unavailable), findsNothing);
      expect(find.byType(WandererError), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('of a list that is not found shows the ordinary error', (
      tester,
    ) async {
      await pump(tester, '/list/list_missing');
      await tester.pump(const Duration(seconds: 5));

      expect(find.text(_unavailable), findsNothing);
      expect(find.byType(WandererError), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('of a downloaded trail still opens from the device', (
      tester,
    ) async {
      final copy = Trail.fromJson({
        ...server.trails.first.toRecord(),
        'name': 'Device copy',
        // Saved before the account was suspended, so the full record.
        'expand': {
          'author': const TestActor(
            id: 'actor-sus',
            preferredUsername: 'sus',
            domain: 'gone.example',
          ).toJson(),
        },
      });
      await pump(tester, '/trail/trail_of_sus', deviceCopy: copy);

      expect(find.text(_unavailable), findsNothing);
      expect(find.text('Device copy'), findsWidgets);
      await unmount(tester);
    });

    testWidgets('fits at 320 dp with the largest text', (tester) async {
      await pump(
        tester,
        '/trail/trail_of_sus',
        size: const Size(320, 568),
        textScale: 2.0,
      );

      expect(find.text(_unavailable), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  });

  group('isSuspendedContent', () {
    DioException answer(int status, Object? body) => DioException(
      requestOptions: RequestOptions(),
      response: Response(
        requestOptions: RequestOptions(),
        statusCode: status,
        data: body,
      ),
    );

    test('accepts a 403 with the code suspended', () {
      expect(
        isSuspendedContent(
          answer(403, {
            'data': {
              'content': {'code': 'suspended'},
            },
          }),
        ),
        isTrue,
      );
    });

    test('refuses another status, another code and other shapes', () {
      final suspended = {
        'data': {
          'content': {'code': 'suspended'},
        },
      };
      expect(isSuspendedContent(answer(404, suspended)), isFalse);
      expect(
        isSuspendedContent(
          answer(403, {
            'data': {
              'content': {'code': 'private'},
            },
          }),
        ),
        isFalse,
      );
      expect(isSuspendedContent(answer(403, 'text')), isFalse);
      expect(isSuspendedContent(answer(403, {'data': 'x'})), isFalse);
      expect(isSuspendedContent(StateError('x')), isFalse);
    });
  });
}
