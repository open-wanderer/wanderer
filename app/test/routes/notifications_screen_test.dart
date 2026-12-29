import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/notification/unread_badge.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/wanderer_notification.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/routes/notifications_screen.dart';

Map<String, Object?> _notification(
  String id,
  String type, {
  Map<String, Object?>? metadata,
  bool seen = false,
}) => {
  'id': id,
  'type': type,
  'metadata': metadata,
  'seen': seen,
  'created': '2026-12-01 10:00:00.000Z',
};

/// Pages, filters and marks [items] as the server would.
class _Server implements HttpClientAdapter {
  final List<Map<String, Object?>> items;
  final Set<String> refused;
  final List<RequestOptions> requests = [];

  _Server(this.items, {this.refused = const {}});

  int get unread => items.where((item) => item['seen'] == false).length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    if (options.method == 'POST') {
      final id = options.path.split('/').last;
      if (refused.contains(id)) return ResponseBody.fromString('{}', 500);
      final item = items.firstWhere((item) => item['id'] == id);
      item['seen'] = true;
      return _json(item);
    }
    final query = options.queryParameters;
    final matching = [
      for (final item in items)
        if (!(query['filter'] as String).contains('seen=false') ||
            item['seen'] == false)
          item,
    ];
    final perPage = query['perPage'] as int;
    if (perPage < 0) return _json({'items': matching});
    final page = query['page'] as int;
    return _json({
      'items': matching.skip((page - 1) * perPage).take(perPage).toList(),
      'totalItems': matching.length,
      'totalPages': (matching.length / perPage).ceil(),
    });
  }

  ResponseBody _json(Object body) => ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

class _StubApi extends Api {
  _StubApi(this._dio);
  final Dio _dio;

  @override
  Dio build() => _dio;
}

class _SignedIn extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user',
    collectionId: '',
    collectionName: 'users',
    actorId: 'me',
    username: 'me',
    preferredUsername: 'me',
    email: '',
    iri: '',
    serverUrl: 'http://localhost',
    created: DateTime(2026),
    updated: DateTime(2026),
  );
}

/// Enough frames for a route change and a few requests in a row.
/// pumpAndSettle would not wait for the requests.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  /// Starts below the screen, on a page with only the badge.
  Future<GoRouter> pump(WidgetTester tester, _Server server) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(
            body: UnreadBadge(child: SizedBox.square(dimension: 24)),
          ),
        ),
        GoRoute(
          path: '/notifications',
          builder: (_, _) => const NotificationsScreen(),
        ),
        GoRoute(
          path: '/trail/:id',
          builder: (_, state) => Text('opened ${state.uri}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost'))
      ..httpClientAdapter = server;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_SignedIn.new),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await settle(tester);
    return router;
  }

  Finder unreadMarks() => find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == 'Unread',
  );

  List<Map<String, Object?>> likes(int count) => [
    for (var i = 0; i < count; i++)
      _notification(
        'n$i',
        'trail_like',
        metadata: {'trail_id': 't$i', 'trail_name': 'Trail $i'},
      ),
  ];

  testWidgets('a tap marks the notification as read and opens its trail', (
    tester,
  ) async {
    final server = _Server(likes(2));
    final router = await pump(tester, server);
    expect(find.text('2'), findsOneWidget);

    router.push('/notifications');
    await settle(tester);
    expect(unreadMarks(), findsNWidgets(2));
    await tester.tap(find.textContaining('liked your trail "Trail 1"'));
    await settle(tester);
    expect(find.text('opened /trail/t1'), findsOneWidget);
    expect(server.items[1]['seen'], isTrue);
    expect(server.items[0]['seen'], isFalse);

    router.pop();
    await settle(tester);
    expect(unreadMarks(), findsOneWidget);
    router.pop();
    await settle(tester);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('a refused mark leaves it unread', (tester) async {
    final server = _Server(likes(1), refused: {'n0'});
    final router = await pump(tester, server);
    router.push('/notifications');
    await settle(tester);
    await tester.tap(find.textContaining('liked'));
    await settle(tester);
    router.pop();
    await settle(tester);
    expect(unreadMarks(), findsOneWidget);
  });

  testWidgets('marks all as read, also those not loaded yet', (tester) async {
    final server = _Server(likes(45));
    final router = await pump(tester, server);
    router.push('/notifications');
    await settle(tester);

    await tester.tap(find.text('Mark all as read'));
    await settle(tester);
    expect(server.unread, 0);
    expect(unreadMarks(), findsNothing);
    expect(find.text('Mark all as read'), findsNothing);
    router.pop();
    await settle(tester);
    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
  });

  testWidgets('finishes marking all after the screen was closed', (
    tester,
  ) async {
    final server = _Server(likes(45));
    final router = await pump(tester, server);
    router.push('/notifications');
    await settle(tester);
    await tester.tap(find.text('Mark all as read'));
    router.pop();
    await settle(tester);
    expect(server.unread, 0);
    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
  });

  testWidgets('says so when not all could be marked', (tester) async {
    final server = _Server(likes(3), refused: {'n1'});
    final router = await pump(tester, server);
    router.push('/notifications');
    await settle(tester);
    await tester.tap(find.text('Mark all as read'));
    await settle(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(NotificationsScreen)),
    );
    expect(container.read(toastProvider), isNotEmpty);
    expect(find.text('Mark all as read'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('loads older notifications while scrolling', (tester) async {
    final server = _Server(likes(45));
    final router = await pump(tester, server);
    router.push('/notifications');
    await settle(tester);
    for (var i = 0; i < 12; i++) {
      await tester.drag(
        find.byType(CustomScrollView),
        const Offset(0, -500),
        warnIfMissed: false,
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.textContaining('"Trail 44"'), findsOneWidget);
  });

  testWidgets('without notifications there is nothing to mark', (tester) async {
    final router = await pump(tester, _Server([]));
    router.push('/notifications');
    await settle(tester);
    expect(find.text('No notifications'), findsOneWidget);
    expect(find.text('Mark all as read'), findsNothing);
  });

  test('each type leads where the web leads', () {
    const trail = {'trail_id': 't', 'trail_name': 'T', 'trail_author': '@a@b'};
    String? location(String type, Map<String, Object?>? metadata) =>
        WandererNotification.fromJson(
          _notification('n', type, metadata: metadata),
        ).location;

    expect(location('new_follower', {'follower': '@a@b'}), '/profile/@a@b');
    expect(location('list_share', {'id': 'l', 'author': '@a@b'}), '/list/l');
    expect(location('trail_share', {'id': 't', 'author': '@a@b'}), '/trail/t');
    expect(location('trail_comment', trail), '/trail/t?tab=comments');
    expect(location('comment_mention', trail), '/trail/t?tab=comments');
    expect(location('trail_like', trail), '/trail/t');
    expect(location('summit_log_create', trail), '/trail/t');
    expect(
      location('trail_mention', {'id': 't', 'author': '@a@b'}),
      '/trail/t',
    );
    expect(location('summit_log_mention', trail), '/trail/t');
    expect(location('trail_like', null), isNull);
    expect(location('from_the_future', trail), isNull);
  });
}
