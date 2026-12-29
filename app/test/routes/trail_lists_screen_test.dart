import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show CheckedState;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/routes/trail_lists_screen.dart';

/// Keeps the lists by id with their trails, as the server would.
class _Server implements HttpClientAdapter {
  final Map<String, List<String>> lists;
  bool refuses = false;

  /// Who the lists are shared with.
  List<String> readers = const [];
  bool trailIsPublic = false;
  String trailAuthor = 'me';
  final List<RequestOptions> requests = [];

  _Server(this.lists);

  Map<String, Object?> _json(String id) => {
    'id': id,
    'name': 'List $id',
    'author': 'me',
    'public': true,
    'trails': lists[id],
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final Object body;
    if (options.path == '/list-share') {
      body = {
        'items': [
          for (final name in readers)
            {
              'id': 's$name',
              'actor': name,
              'permission': 'view',
              'expand': {
                'actor': {
                  ...Actor.mock().toJson(),
                  'id': name,
                  'username': name,
                  'iri': 'https://example.com/$name',
                  'is_local': true,
                },
              },
            },
        ],
      };
    } else if (options.path == '/trail-share') {
      body = {'items': []};
    } else if (options.path == '/trail/t') {
      body = {'id': 't', 'public': trailIsPublic, 'author': trailAuthor};
    } else if (options.method == 'GET') {
      body = {
        'items': [for (final id in lists.keys) _json(id)],
      };
    } else if (refuses) {
      return ResponseBody.fromString('{}', 500);
    } else {
      final id = options.path.split('/').last;
      final change = options.data as Map<String, dynamic>;
      if (change['trails+'] case final String trail) lists[id]!.add(trail);
      if (change['trails-'] case final String trail) lists[id]!.remove(trail);
      body = _json(id);
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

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

void main() {
  Future<void> pump(WidgetTester tester, _Server server) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const TrailListsScreen(trailId: 't'),
        ),
        GoRoute(
          path: '/list/create',
          builder: (_, _) => const Text('create page'),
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
    await tester.pumpAndSettle();
  }

  /// Lets the toast and the delayed refresh of the lists run out.
  Future<void> expireTimers(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 6));

  bool ticked(WidgetTester tester, String name) =>
      tester.getSemantics(find.text(name)).flagsCollection.isChecked ==
      CheckedState.isTrue;

  double top(WidgetTester tester, String name) =>
      tester.getTopLeft(find.text(name)).dy;

  testWidgets('shows the own lists, those with the trail first', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final server = _Server({
      'a': [],
      'b': ['other', 't'],
    });
    await pump(tester, server);

    expect(
      server.requests.single.queryParameters,
      containsPair('filter', 'author="me"'),
    );
    expect(ticked(tester, 'List a'), isFalse);
    expect(ticked(tester, 'List b'), isTrue);
    expect(top(tester, 'List b'), lessThan(top(tester, 'List a')));
    expect(find.text('2 Trails'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a tap adds the trail, another takes it out', (tester) async {
    final semantics = tester.ensureSemantics();
    final server = _Server({
      'a': ['other'],
      'b': ['t'],
    });
    await pump(tester, server);

    await tester.tap(find.text('List a'));
    await tester.pumpAndSettle();
    expect(server.requests.map((request) => request.path), contains('/list/a'));
    expect(server.lists['a'], ['other', 't']);
    expect(ticked(tester, 'List a'), isTrue);
    expect(top(tester, 'List b'), lessThan(top(tester, 'List a')));

    await tester.tap(find.text('List b'));
    await tester.pumpAndSettle();
    expect(server.lists['b'], isEmpty);
    expect(ticked(tester, 'List b'), isFalse);
    expect(top(tester, 'List b'), lessThan(top(tester, 'List a')));
    await expireTimers(tester);
    semantics.dispose();
  });

  testWidgets('a private trail is offered to those who can open the list', (
    tester,
  ) async {
    final server = _Server({'a': []})..readers = ['anna'];
    await pump(tester, server);
    await tester.tap(find.text('List a'));
    // The row shows a spinner behind the question.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(server.lists['a'], ['t']);
    expect(find.textContaining('anna can open this list'), findsOneWidget);

    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(server.requests.last.method, 'PUT');
    expect(server.requests.last.path, '/trail-share');
    expect(server.requests.last.data['actor'], 'https://example.com/anna');
    await expireTimers(tester);
  });

  testWidgets('public trails and those of others are added without asking', (
    tester,
  ) async {
    for (final (public, author) in [(true, 'me'), (false, 'lena')]) {
      final server = _Server({'a': []})
        ..readers = ['anna']
        ..trailIsPublic = public
        ..trailAuthor = author;
      await tester.pumpWidget(const SizedBox());
      await pump(tester, server);
      await tester.tap(find.text('List a'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(server.lists['a'], ['t']);
      await expireTimers(tester);
    }
  });

  testWidgets('a refused change leaves the list as it was', (tester) async {
    final semantics = tester.ensureSemantics();
    final server = _Server({'a': []})..refuses = true;
    await pump(tester, server);

    await tester.tap(find.text('List a'));
    await tester.pumpAndSettle();
    expect(ticked(tester, 'List a'), isFalse);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TrailListsScreen)),
    );
    expect(container.read(toastProvider), isNotEmpty);
    await expireTimers(tester);
    semantics.dispose();
  });

  testWidgets('the search narrows the lists by name', (tester) async {
    await pump(tester, _Server({'a': [], 'b': []}));
    await tester.enterText(find.byType(TextField), 'LIST B');
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('List a'), findsNothing);
    expect(find.text('List b'), findsOneWidget);
  });

  testWidgets('without lists it offers to create one', (tester) async {
    await pump(tester, _Server({}));
    await tester.tap(find.text('Create list'));
    await tester.pumpAndSettle();
    expect(find.text('create page'), findsOneWidget);
  });
}
