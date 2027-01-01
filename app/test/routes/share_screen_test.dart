import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/base/wanderer_actor_search.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/object_share.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';
import 'package:wanderer/routes/share_screen.dart';

/// Keeps shares and link shares as the server would.
class _Server implements HttpClientAdapter {
  final List<Map<String, dynamic>> shares = [];
  final List<Map<String, dynamic>> links = [];

  /// Requests with this method are refused.
  String? refuses;
  final List<RequestOptions> requests = [];
  int _next = 0;

  static const people = {'anna': true, 'me': true, 'lena': true, 'remo': false};

  static Map<String, dynamic> actor(String name) => {
    ...Actor.mock().toJson(),
    'id': name,
    'username': name,
    'preferred_username': name,
    'iri': 'https://example.com/$name',
    'domain': people[name]! ? 'localhost' : 'other.example',
    'is_local': people[name],
  };

  void share(String kind, String object, String name, {bool edit = false}) =>
      shares.add({
        'id': 's${_next++}',
        'kind': kind,
        'actor': name,
        kind: object,
        'permission': edit ? 'edit' : 'view',
        'expand': {'actor': actor(name)},
      });

  Iterable<RequestOptions> sent(String method) =>
      requests.where((request) => request.method == method);

  Object? _answer(RequestOptions options) {
    final [_, resource, ...rest] = options.path.split('/');
    final data = options.data as Map<String, dynamic>?;
    if (resource == 'search') {
      // The real server answers a limit with an error.
      if (options.queryParameters.containsKey('limit')) return {};
      return {
        'hits': [for (final name in people.keys) actor(name)],
      };
    }
    final isLink = resource == 'trail-link-share';
    final kind = resource.split('-').first;
    final store = isLink ? links : shares;
    switch (options.method) {
      case 'GET':
        final filter = options.queryParameters['filter'] as String;
        final [field, value] = filter.replaceAll("'", '').split('=');
        return {
          'items': [
            for (final share in store)
              if ((isLink || share['kind'] == kind) && share[field] == value)
                share,
          ],
        };
      case 'PUT':
        if (isLink) {
          links.add({'id': 'l', 'token': 'tok', 'trail': data!['trail']});
          return links.last;
        }
        share(kind, data![kind], (data['actor'] as String).split('/').last);
        return shares.last;
      case 'POST':
        final share = store.firstWhere((share) => share['id'] == rest.single);
        return share..addAll(data!);
      case 'DELETE':
        store.removeWhere((share) => share['id'] == rest.single);
        return {};
    }
    return null;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final refused = options.method == refuses;
    return ResponseBody.fromString(
      jsonEncode(refused ? {} : _answer(options)),
      refused ? 400 : 200,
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
    serverUrl: 'http://localhost/',
    created: DateTime(2026),
    updated: DateTime(2026),
  );
}

class _Online extends OnlineStatus {
  _Online(this._online);
  final bool _online;

  @override
  bool build() => _online;
}

class _StubTrail extends TrailNotifier {
  _StubTrail(this._trail);
  final Trail _trail;

  @override
  Trail build(String id) => _trail;
}

class _StubList extends ListNotifier {
  _StubList(this._list);
  final WandererList _list;

  @override
  WandererList build(String id) => _list;
}

Trail _trail(String id, {bool public = false, String author = 'me'}) =>
    Trail.mock().copyWith(
      id: id,
      name: 'Trail $id',
      public: public,
      author: author,
    );

void main() {
  late _Server server;
  late List<String> copied;

  setUp(() => server = _Server());

  /// Enough frames for requests and dialogs.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pump(
    WidgetTester tester,
    ShareTarget target, {
    bool public = false,
    bool online = true,
    List<Trail> trails = const [],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 1200);
    addTearDown(tester.view.reset);
    copied = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add(call.arguments['text'] as String);
        }
        return null;
      },
    );
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost'))
      ..httpClientAdapter = server;
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_SignedIn.new),
          onlineStatusProvider.overrideWith(() => _Online(online)),
          trailProvider('t')
              .overrideWith(() => _StubTrail(_trail('t', public: public))),
          listProvider('l').overrideWith(
            () => _StubList(
              WandererList(
                id: 'l',
                name: 'Rockies',
                author: 'me',
                public: public,
                expand: ListExpand(trails: trails),
              ),
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ShareScreen(
            target: target,
            id: target == ShareTarget.trail ? 't' : 'l',
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> search(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), 'someone');
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
  }

  Future<void> pick(WidgetTester tester, String name) async {
    await search(tester);
    await tester.tap(find.widgetWithText(ListTile, name).last);
    await settle(tester);
  }

  List<ToastMessage> toasts(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(ShareScreen)))
          .read(toastProvider);

  Future<void> expireTimers(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 6));

  testWidgets('sharing a trail lets the person view it', (tester) async {
    await pump(tester, ShareTarget.trail);
    expect(find.text('Not shared with anyone'), findsOneWidget);

    await pick(tester, 'anna');
    expect(server.sent('PUT').single.path, '/trail-share');
    expect(server.sent('PUT').single.data, {
      'actor': 'https://example.com/anna',
      'trail': 't',
      'permission': 'view',
    });
    expect(find.text('Not shared with anyone'), findsNothing);
    expect(find.widgetWithText(ListTile, 'anna'), findsOneWidget);
    expect(find.text('Can view'), findsOneWidget);
  });

  testWidgets('the search leaves out the user and those with access', (
    tester,
  ) async {
    server.share('trail', 't', 'anna');
    await pump(tester, ShareTarget.trail);
    await search(tester);

    expect(find.widgetWithText(ListTile, 'lena'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'me'), findsNothing);
    // The results are as wide as the search field.
    final field = tester.getRect(find.byType(TextField));
    final result = tester.getRect(find.widgetWithText(ListTile, 'lena'));
    expect(result.left, field.left);
    expect(result.right, field.right);
    // Only the row of the existing share.
    expect(find.widgetWithText(ListTile, 'anna'), findsOneWidget);
  });

  testWidgets('a private trail is not shared with another server', (
    tester,
  ) async {
    await pump(tester, ShareTarget.trail);
    await pick(tester, 'remo');
    expect(server.sent('PUT'), isEmpty);
    expect(toasts(tester).single.text, contains('must be public'));
    await expireTimers(tester);
  });

  testWidgets('people on another server can only view', (tester) async {
    await pump(tester, ShareTarget.trail, public: true);
    await pick(tester, 'remo');
    expect(server.sent('PUT'), hasLength(1));
    final permission = tester.widget<DropdownButton<bool>>(
      find.byType(DropdownButton<bool>),
    );
    expect(permission.onChanged, isNull);
    expect(find.text('@remo@other.example'), findsOneWidget);
  });

  testWidgets('the permission can be changed', (tester) async {
    server.share('trail', 't', 'anna');
    await pump(tester, ShareTarget.trail);
    await tester.tap(find.text('Can view'));
    await settle(tester);
    await tester.tap(find.text('Can edit').last);
    await settle(tester);
    expect(server.sent('POST').single.path, '/trail-share/s0');
    expect(server.sent('POST').single.data, {'permission': 'edit'});
    expect(find.text('Can edit'), findsOneWidget);
  });

  testWidgets('removing someone asks first', (tester) async {
    server.share('trail', 't', 'anna');
    await pump(tester, ShareTarget.trail);
    await tester.tap(find.byTooltip('Remove'));
    await settle(tester);
    expect(find.text('Stop sharing with anna?'), findsOneWidget);
    expect(find.textContaining('stay shared'), findsNothing);
    expect(server.sent('DELETE'), isEmpty);

    await tester.tap(find.text('Remove'));
    await settle(tester);
    expect(server.shares, isEmpty);
    expect(find.text('Not shared with anyone'), findsOneWidget);
  });

  testWidgets('a refused change says so and changes nothing', (tester) async {
    server.share('trail', 't', 'anna');
    server.refuses = 'DELETE';
    await pump(tester, ShareTarget.trail);
    await tester.tap(find.byTooltip('Remove'));
    await settle(tester);
    await tester.tap(find.text('Remove'));
    await settle(tester);
    expect(toasts(tester), hasLength(1));
    expect(find.widgetWithText(ListTile, 'anna'), findsOneWidget);
    await expireTimers(tester);
  });

  testWidgets('offline nothing is sent', (tester) async {
    await pump(tester, ShareTarget.trail, online: false);
    await tester.tap(find.text('Everyone with the link'));
    await settle(tester);
    expect(server.sent('PUT'), isEmpty);
    expect(toasts(tester), hasLength(1));
    await expireTimers(tester);
  });

  testWidgets('the link carries the token while everyone may open it', (
    tester,
  ) async {
    await pump(tester, ShareTarget.trail);
    await tester.tap(find.text('Copy Link'));
    await settle(tester);

    await tester.tap(find.text('Everyone with the link'));
    await settle(tester);
    expect(server.links, hasLength(1));
    await tester.tap(find.text('Copy Link'));
    await settle(tester);

    await tester.tap(find.text('Limited'));
    await settle(tester);
    expect(server.links, isEmpty);
    await tester.tap(find.text('Copy Link'));
    await settle(tester);

    const plain = 'http://localhost/trail/view/@me/t';
    expect(copied, [plain, '$plain?share=tok', plain]);
    await expireTimers(tester);
  });

  testWidgets('a public trail only offers link access to turn it off', (
    tester,
  ) async {
    await pump(tester, ShareTarget.trail, public: true);
    expect(find.text('Limited'), findsNothing);
    expect(find.textContaining('This is public'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    server.links.add({'id': 'l', 'token': 'tok', 'trail': 't'});
    await pump(tester, ShareTarget.trail, public: true);
    await tester.tap(find.text('Limited'));
    await settle(tester);
    expect(server.links, isEmpty);
    expect(find.text('Limited'), findsNothing);
  });

  group('a list', () {
    final trails = [
      _trail('private'),
      _trail('known'),
      _trail('public', public: true),
      _trail('foreign', author: 'lena'),
    ];

    testWidgets('is shared with the own private trails that are missing', (
      tester,
    ) async {
      server.share('trail', 'known', 'anna');
      await pump(tester, ShareTarget.list, trails: trails);
      await pick(tester, 'anna');

      expect(
        [
          for (final request in server.sent('PUT'))
            (request.path, request.data['list'] ?? request.data['trail']),
        ],
        [('/list-share', 'l'), ('/trail-share', 'private')],
      );
    });

    testWidgets('shares no private trails with another server', (tester) async {
      await pump(tester, ShareTarget.list, public: true, trails: trails);
      await pick(tester, 'remo');
      expect(server.sent('PUT').single.path, '/list-share');
    });

    testWidgets('has no link access, and says trails stay shared', (
      tester,
    ) async {
      server.share('list', 'l', 'anna');
      await pump(tester, ShareTarget.list, trails: trails);
      expect(find.text('Everyone with the link'), findsNothing);
      await tester.tap(find.text('Copy Link'));
      await settle(tester);
      expect(copied, ['http://localhost/lists/@me/l']);

      await tester.tap(find.byTooltip('Remove'));
      await settle(tester);
      expect(find.textContaining('stay shared'), findsOneWidget);
      await expireTimers(tester);
    });
  });

  testWidgets('the search says when nobody is left', (tester) async {
    for (final name in ['anna', 'lena', 'remo']) {
      server.share('trail', 't', name);
    }
    await pump(tester, ShareTarget.trail);
    await search(tester);
    expect(find.byType(WandererActorSearch), findsOneWidget);
    expect(find.text('Nobody else found'), findsOneWidget);
  });
}
