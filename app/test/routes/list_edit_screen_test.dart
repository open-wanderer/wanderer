import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tiptap_flutter/tiptap_flutter.dart';
import 'package:wanderer/components/base/wanderer_rich_text_editor.dart';
import 'package:wanderer/components/list/list_dropdown.dart';
import 'package:wanderer/components/list/list_trail_tile.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/list_share.dart';
import 'package:wanderer/models/settings.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/routes/create_screen.dart';
import 'package:wanderer/routes/list_edit_screen.dart';

class _FakeEditorController extends Fake implements EditorController {
  final _states = StreamController<EditorStatePayload>.broadcast();
  String html = '';

  @override
  Future<void> initialize({String? content, bool editable = true}) async =>
      html = content ?? '';

  @override
  Future<String> getHTML() async => html;

  @override
  Stream<EditorStatePayload> get editorStateStream => _states.stream;

  @override
  Stream<EngineState> get engineStateStream => const Stream.empty();

  @override
  EngineState get engineState => EngineState.uninitialized;

  @override
  Widget get webViewWidget => const SizedBox.shrink();

  @override
  EditorStatePayload? get editorState => null;

  @override
  List<String> get activeMarks => const [];

  @override
  bool isCommandActive(String commandName) => false;

  @override
  void dispose() => _states.close();
}

/// Answers each request with what [answer] returns, or 500 for null.
class _Adapter implements HttpClientAdapter {
  Object? Function(RequestOptions options) answer = (_) => null;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final body = answer(options);
    return ResponseBody.fromString(
      jsonEncode(body ?? {'message': 'failed'}),
      body == null ? 500 : 200,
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

class _Online extends OnlineStatus {
  _Online(this._online);
  final bool _online;

  @override
  bool build() => _online;
}

class _PrivacySettings extends SettingsNotifier {
  _PrivacySettings(this._lists);
  final String _lists;

  @override
  Settings? build() => Settings.fromJson({
    'language': 'en',
    'unit': 'metric',
    'mapFocus': 'trails',
    'privacy': {'account': 'public', 'trails': 'private', 'lists': _lists},
  });
}

Trail _trail(String id, {bool public = true, String author = 'me'}) =>
    Trail.mock().copyWith(
      id: id,
      name: 'Trail $id',
      photos: const [],
      public: public,
      author: author,
      expand: null,
    );

WandererList _list({
  bool public = false,
  List<Trail>? trails,
  String author = 'me',
}) {
  final visible = trails ?? [_trail('a'), _trail('b')];
  return WandererList(
    id: 'l1',
    name: 'Rockies',
    description: '<p>Text</p>',
    author: author,
    public: public,
    trails: ['hidden', for (final trail in visible) trail.id],
    expand: ListExpand(trails: visible),
  );
}

/// Enough frames for a route, sheet or dialog to open. The engine stub never
/// becomes ready, so the editor's spinner would keep pumpAndSettle waiting.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Map<String, Object?> _hit(String id, String name) => {
  'id': id,
  'author': 'me',
  'author_name': 'me',
  'author_avatar': '',
  'name': name,
  'description': '',
  'location': '',
  'distance': 1000.0,
  'elevation_gain': 0.0,
  'elevation_loss': 0.0,
  'duration': 0.0,
  'completed': false,
  'date': 0,
  'created': 0,
  'public': true,
  'thumbnail': '',
  'like_count': 0,
  'gpx': '',
  '_geo': {'lat': 0.0, 'lng': 0.0},
};

void main() {
  late _Adapter server;

  setUp(() {
    server = _Adapter()..answer = (_) => {'id': 'l1', 'name': 'Rockies'};
    debugEditorControllerFactory = _FakeEditorController.new;
  });
  tearDown(() => debugEditorControllerFactory = null);

  Future<void> pump(
    WidgetTester tester,
    Widget screen, {
    String privacy = 'private',
    bool online = true,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(402, 1400);
    addTearDown(tester.view.reset);

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('start')),
          routes: [GoRoute(path: 'screen', builder: (_, _) => screen)],
        ),
        GoRoute(
          path: '/list/create',
          builder: (_, _) => const Text('create page'),
        ),
        GoRoute(
          path: '/list/:id',
          builder: (_, state) => Text('list ${state.pathParameters['id']}'),
        ),
        GoRoute(
          path: '/list/:id/share',
          builder: (_, state) => Text('share ${state.pathParameters['id']}'),
        ),
        GoRoute(
          path: '/list/:id/edit',
          builder: (_, state) =>
              Text('edit ${(state.extra as WandererList).name}'),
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
          onlineStatusProvider.overrideWith(() => _Online(online)),
          settingsProvider.overrideWith(() => _PrivacySettings(privacy)),
          unitProvider.overrideWithValue('metric'),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    router.go('/screen');
    await settle(tester);
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
  }

  /// Lets the toast and the delayed refresh of the lists run out.
  Future<void> expireTimers(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 6));

  List<String> fieldsOf(RequestOptions request) => [
    for (final field in (request.data as FormData).fields)
      '${field.key}=${field.value}',
  ];

  Iterable<RequestOptions> requestsTo(String path) =>
      server.requests.where((request) => request.path == path);

  group('a new list', () {
    testWidgets('is created and opened', (tester) async {
      await pump(tester, const ListEditScreen());
      await tester.enterText(find.byType(TextField).first, ' Rockies ');
      await save(tester);

      final request = requestsTo('/list/form').single;
      expect(request.method, 'PUT');
      expect(
        fieldsOf(request),
        containsAll(['name=Rockies', 'public=false', 'author=me']),
      );
      expect(find.text('list l1'), findsOneWidget);
      await expireTimers(tester);
    });

    testWidgets('needs a name', (tester) async {
      await pump(tester, const ListEditScreen());
      await tester.enterText(find.byType(TextField).first, '  ');
      await save(tester);

      expect(server.requests, isEmpty);
      expect(find.byType(ListEditScreen), findsOneWidget);
    });

    testWidgets('starts with the visibility of the privacy settings', (
      tester,
    ) async {
      await pump(tester, const ListEditScreen(), privacy: 'public');
      await tester.enterText(find.byType(TextField).first, 'Rockies');
      await save(tester);
      expect(
        fieldsOf(requestsTo('/list/form').single),
        contains('public=true'),
      );
      await expireTimers(tester);
    });

    testWidgets('can be made public, with a hint about other servers', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, const ListEditScreen());
      expect(
        tester.getSemantics(find.text('Private')),
        isSemantics(isChecked: true),
      );
      await tester.enterText(find.byType(TextField).first, 'Rockies');
      await tester.tap(find.text('Public'));
      await settle(tester);
      expect(
        tester.getSemantics(find.text('Public')),
        isSemantics(isChecked: true),
      );
      expect(find.textContaining('followers on other servers'), findsOneWidget);

      await save(tester);
      expect(
        fieldsOf(requestsTo('/list/form').single),
        contains('public=true'),
      );
      await expireTimers(tester);
      semantics.dispose();
    });

    testWidgets('stays open with its input when saving fails', (tester) async {
      server.answer = (_) => null;
      await pump(tester, const ListEditScreen());
      await tester.enterText(find.byType(TextField).first, 'Rockies');
      await save(tester);

      expect(find.byType(ListEditScreen), findsOneWidget);
      expect(find.text('Rockies'), findsOneWidget);
      await expireTimers(tester);
    });

    testWidgets('gets the trails picked in the search', (tester) async {
      server.answer = (request) => request.path == '/search/trails'
          ? {
              'hits': [_hit('found', 'Found trail')],
            }
          : {'id': 'l1', 'name': 'Rockies'};
      await pump(tester, const ListEditScreen());
      await tester.enterText(find.byType(TextField).first, 'Rockies');
      await tester.tap(find.text('Add trails'));
      await settle(tester);
      await tester.tap(find.text('Found trail'));
      await settle(tester);
      await tester.tap(find.byType(BackButton).last);
      await settle(tester);

      expect(find.text('Found trail'), findsOneWidget);
      await save(tester);
      expect(
        fieldsOf(requestsTo('/list/form').single),
        contains('trails=found'),
      );
      await expireTimers(tester);
    });
  });

  group('the trail search', () {
    Map<String, dynamic> lastSearch() =>
        (requestsTo('/search/trails').last.data as Map)['options'];

    Future<void> open(WidgetTester tester, {int totalPages = 1}) async {
      server.answer = (request) => switch (request.path) {
        '/search/trails' => {
          'hits': [
            for (var i = 0; i < 30; i++)
              _hit(
                '${(request.data as Map)['options']['page']}-$i',
                'Trail ${(request.data as Map)['options']['page']}-$i',
              ),
          ],
          'totalPages': totalPages,
        },
        '/trail/filter' => {
          'min_distance': 0,
          'max_distance': 10000,
          'min_elevation_gain': 0,
          'max_elevation_gain': 1000,
          'min_elevation_loss': 0,
          'max_elevation_loss': 1000,
          'min_duration': 0,
          'max_duration': 1000,
        },
        _ => {'id': 'l1', 'name': 'Rockies'},
      };
      await pump(tester, const ListEditScreen());
      await tester.tap(find.text('Add trails'));
      await settle(tester);
    }

    testWidgets('filters and sorts like other trail lists', (tester) async {
      await open(tester);
      expect(lastSearch()['filter'][0], 'author = me');
      expect(lastSearch()['sort'], ['created:desc']);

      await tester.ensureVisible(find.text('Difficulty'));
      await tester.tap(find.text('Difficulty'));
      await settle(tester);
      await tester.tap(find.text('Easy'));
      await settle(tester);
      expect(lastSearch()['filter'][0], 'author = me');
      expect(lastSearch()['filter'][1], contains('difficulty'));
    });

    testWidgets('looks among own and public trails, best match first', (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(find.byType(TextField).last, 'lake');
      await settle(tester);
      expect(lastSearch()['filter'][0], 'author = me OR public = true');
      expect(lastSearch().containsKey('sort'), isFalse);
    });

    testWidgets('loads more while scrolling', (tester) async {
      await open(tester, totalPages: 2);
      expect(lastSearch()['page'], 1);
      await tester.drag(find.text('Trail 1-3'), const Offset(0, -1500));
      await settle(tester);
      expect(lastSearch()['page'], 2);
      await tester.drag(find.byType(ListView).last, const Offset(0, -500));
      await settle(tester);
      expect(find.text('Trail 2-0'), findsOneWidget);
    });
  });

  group('an existing list', () {
    testWidgets('does not send trails that did not change', (tester) async {
      await pump(tester, ListEditScreen(list: _list()));
      await tester.enterText(find.byType(TextField).first, 'Renamed');
      await save(tester);

      final fields = fieldsOf(requestsTo('/list/form/l1').single);
      expect(fields, containsAll(['name=Renamed', 'description=<p>Text</p>']));
      expect(fields.where((field) => field.startsWith('trails')), isEmpty);
      expect(find.text('start'), findsOneWidget);
      await expireTimers(tester);
    });

    testWidgets('keeps trails its editor cannot see', (tester) async {
      await pump(tester, ListEditScreen(list: _list()));
      expect(find.textContaining("1 trail you can't see"), findsOneWidget);
      await tester.tap(find.byTooltip('Remove').first);
      await settle(tester);
      await save(tester);

      final fields = fieldsOf(requestsTo('/list/form/l1').single);
      expect(fields.where((field) => field.startsWith('trails')), [
        'trails=hidden',
        'trails=b',
      ]);
      await expireTimers(tester);
    });

    testWidgets('sends the new order after a press and hold', (tester) async {
      await pump(tester, ListEditScreen(list: _list()));
      expect(
        find.text('Long-press and drag to reorder trails.'),
        findsOneWidget,
      );
      final row = find.byType(ListTrailTile).first;
      final drag = await tester.startGesture(tester.getCenter(row));
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 10; i++) {
        await drag.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await drag.up();
      await settle(tester);
      await save(tester);

      final fields = fieldsOf(requestsTo('/list/form/l1').single);
      expect(fields.where((field) => field.startsWith('trails')), [
        'trails=hidden',
        'trails=b',
        'trails=a',
      ]);
      await expireTimers(tester);
    });

    testWidgets('gives no reorder hint for a single trail', (tester) async {
      await pump(tester, ListEditScreen(list: _list(trails: [_trail('a')])));
      expect(find.byType(ListTrailTile), findsOneWidget);
      expect(find.textContaining('Long-press'), findsNothing);
    });

    testWidgets('asks before leaving with changes', (tester) async {
      await pump(tester, ListEditScreen(list: _list()));
      await tester.enterText(find.byType(TextField).first, 'Renamed');
      await tester.pump();
      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect(find.text('Discard your changes to this list?'), findsOneWidget);

      await tester.tap(find.text('Discard'));
      await settle(tester);
      expect(find.text('start'), findsOneWidget);
      expect(server.requests, isEmpty);
    });

    testWidgets('closes without asking when nothing changed', (tester) async {
      await pump(tester, ListEditScreen(list: _list()));
      await tester.tap(find.byType(BackButton));
      await settle(tester);
      expect(find.text('start'), findsOneWidget);
    });
  });

  group('private trails in a public list', () {
    final list = _list(
      public: true,
      trails: [
        _trail('mine', public: false),
        _trail('theirs', public: false, author: 'other'),
      ],
    );

    testWidgets('are published only after a yes, and only own ones', (
      tester,
    ) async {
      await pump(tester, ListEditScreen(list: list));
      await save(tester);
      expect(server.requests, isEmpty);
      await tester.tap(find.text('Make public'));
      await settle(tester);

      expect(fieldsOf(requestsTo('/trail/form/mine').single), [
        'id=mine',
        'public=true',
      ]);
      expect(requestsTo('/trail/form/theirs'), isEmpty);
      expect(requestsTo('/list/form/l1'), hasLength(1));
      await expireTimers(tester);
    });

    testWidgets('stay private on request', (tester) async {
      await pump(tester, ListEditScreen(list: list));
      await save(tester);
      await tester.tap(find.text('Keep private'));
      await settle(tester);

      expect(requestsTo('/trail/form/mine'), isEmpty);
      expect(requestsTo('/list/form/l1'), hasLength(1));
      await expireTimers(tester);
    });

    testWidgets('cancel saves nothing', (tester) async {
      await pump(tester, ListEditScreen(list: list));
      await save(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      expect(server.requests, isEmpty);
      expect(find.byType(ListEditScreen), findsOneWidget);
    });
  });

  group('a private trail added to a shared list', () {
    Map<String, dynamic> actor(String id, {bool local = true}) => {
      ...Actor.mock().toJson(),
      'id': id,
      'username': id,
      'iri': 'https://example.com/$id',
      'is_local': local,
    };

    /// Adds the user's private trail 'found' and saves.
    Future<void> addAndSave(
      WidgetTester tester, {
      WandererList? list,
      List<Map<String, dynamic>> readers = const [],
      bool public = false,
    }) async {
      server.answer = (request) => switch (request.path) {
        '/search/trails' => {
          'hits': [
            {..._hit('found', 'Found trail'), 'public': public},
          ],
        },
        '/list-share' => {
          'items': [
            for (final reader in readers)
              {
                'id': 's${reader['id']}',
                'actor': reader['id'],
                'list': 'l1',
                'permission': 'view',
                'expand': {'actor': reader},
              },
          ],
        },
        '/trail-share' => {'items': []},
        _ => {'id': 'l1', 'name': 'Rockies'},
      };
      // 'old' is private too, but was in the list before.
      await pump(
        tester,
        ListEditScreen(
          list: list ?? _list(trails: [_trail('old', public: false)]),
        ),
      );
      await tester.tap(find.text('Add trails'));
      await settle(tester);
      await tester.tap(find.text('Found trail'));
      await settle(tester);
      await tester.tap(find.byType(BackButton).last);
      await settle(tester);
      await save(tester);
    }

    Iterable<Object?> shared() =>
        requestsTo('/trail-share')
            .where((request) => request.method == 'PUT')
            .map((request) => request.data);

    testWidgets('is shared after a yes with those on this server', (
      tester,
    ) async {
      await addAndSave(
        tester,
        readers: [actor('anna'), actor('remo', local: false)],
      );
      expect(
        find.textContaining('anna can open this list, but not the private'),
        findsOneWidget,
      );
      expect(requestsTo('/list/form/l1'), isEmpty);

      await tester.tap(find.text('Share'));
      await settle(tester);
      expect(requestsTo('/list/form/l1'), hasLength(1));
      expect(shared(), [
        {
          'actor': 'https://example.com/anna',
          'trail': 'found',
          'permission': 'view',
        },
      ]);
      await expireTimers(tester);
    });

    testWidgets('stays private after a no', (tester) async {
      await addAndSave(tester, readers: [actor('anna')]);
      await tester.tap(find.text("Don't share"));
      await settle(tester);
      expect(requestsTo('/list/form/l1'), hasLength(1));
      expect(shared(), isEmpty);
      await expireTimers(tester);
    });

    testWidgets('goes back to editing without an answer', (tester) async {
      await addAndSave(tester, readers: [actor('anna')]);
      await tester.tapAt(const Offset(5, 5));
      await settle(tester);
      expect(requestsTo('/list/form/l1'), isEmpty);
      expect(find.byType(ListEditScreen), findsOneWidget);
    });

    testWidgets('is offered to the author of the list', (tester) async {
      final list = _list(author: 'lena');
      await addAndSave(
        tester,
        list: list.copyWith(
          expand: list.expand!.copyWith(author: Actor.fromJson(actor('lena'))),
        ),
        readers: [actor('me')],
      );
      expect(find.textContaining('lena can open this list'), findsOneWidget);
    });

    testWidgets('asks nothing when the trail is public or nobody is left', (
      tester,
    ) async {
      await addAndSave(tester, readers: [actor('anna')], public: true);
      expect(find.byType(AlertDialog), findsNothing);
      expect(requestsTo('/list/form/l1'), hasLength(1));
      await expireTimers(tester);

      server.requests.clear();
      await tester.pumpWidget(const SizedBox());
      await addAndSave(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(requestsTo('/list/form/l1'), hasLength(1));
      await expireTimers(tester);
    });
  });

  group('the list menu', () {
    Widget page(WandererList list) => Scaffold(
      appBar: AppBar(actions: [ListDropdown(list: list)]),
    );

    testWidgets('is hidden from those who may not edit', (tester) async {
      await pump(tester, page(_list(author: 'other')));
      expect(find.byType(PopupMenuButton<ListAction>), findsNothing);
    });

    testWidgets('offers to share to the author only', (tester) async {
      await pump(tester, page(_list()));
      await tester.tap(find.byType(PopupMenuButton<ListAction>));
      await settle(tester);
      await tester.tap(find.text('Share'));
      await settle(tester);
      expect(find.text('share l1'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      final list = _list(author: 'other');
      await pump(
        tester,
        page(
          list.copyWith(
            expand: list.expand!.copyWith(
              listShareViaList: const [
                ListShare(
                  actor: 'me',
                  list: 'l1',
                  permission: ListPermission.edit,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byType(PopupMenuButton<ListAction>));
      await settle(tester);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Share'), findsNothing);
    });

    testWidgets('edits a fresh copy', (tester) async {
      server.answer = (_) => {'id': 'l1', 'name': 'Newer name'};
      await pump(tester, page(_list()));
      await tester.tap(find.byType(PopupMenuButton<ListAction>));
      await settle(tester);
      await tester.tap(find.text('Edit'));
      await settle(tester);
      expect(find.text('edit Newer name'), findsOneWidget);
    });

    testWidgets('deletes after confirmation and leaves the page', (
      tester,
    ) async {
      await pump(tester, page(_list()));
      await tester.tap(find.byType(PopupMenuButton<ListAction>));
      await settle(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(server.requests, isEmpty);

      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(requestsTo('/list/l1').single.method, 'DELETE');
      expect(find.text('start'), findsOneWidget);
      await expireTimers(tester);
    });
  });

  group('the create screen', () {
    testWidgets('offers a new list below the new trail', (tester) async {
      await pump(tester, const CreateScreen());
      expect(
        tester.getTopLeft(find.text('New List')).dy,
        greaterThan(tester.getTopLeft(find.text('Import file')).dy),
      );
      await tester.tap(find.text('Create list'));
      await settle(tester);
      expect(find.text('create page'), findsOneWidget);
    });

    testWidgets('needs a connection for a new list', (tester) async {
      await pump(tester, const CreateScreen(), online: false);
      await tester.tap(find.text('Create list'), warnIfMissed: false);
      await settle(tester);
      expect(find.text('create page'), findsNothing);
    });
  });
}
