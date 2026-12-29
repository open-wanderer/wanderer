import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tiptap_flutter/tiptap_flutter.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/wanderer_rich_text_editor.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/entities/user_entity.dart';

import '../../support/editor_state.dart';

class _Engine extends Fake implements EditorController {
  final _states = StreamController<EditorStatePayload>.broadcast();
  final inserted = <String>[];

  @override
  EditorStatePayload? editorState;

  void show(List<Object> content, {int? cursor}) {
    editorState = stateOf(content, cursor: cursor);
    _states.add(editorState!);
  }

  @override
  Future<void> initialize({String? content, bool editable = true}) async {}
  @override
  Future<String> getHTML() async => '<p></p>';
  @override
  Future<EditorStatePayload> getState() async => editorState!;
  @override
  Future<void> insertContentAt(dynamic position, String content) async =>
      inserted.add('$position $content');
  @override
  Stream<EditorStatePayload> get editorStateStream => _states.stream;
  @override
  Stream<EngineState> get engineStateStream => const Stream.empty();
  @override
  EngineState get engineState => EngineState.uninitialized;
  @override
  Widget get webViewWidget => const SizedBox.shrink();
  @override
  List<String> get activeMarks => const [];
  @override
  bool isCommandActive(String commandName) => false;
  @override
  void dispose() => _states.close();
}

class _Adapter implements HttpClientAdapter {
  final queries = <Map<String, dynamic>>[];
  bool offline = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    queries.add(options.queryParameters);
    if (offline) throw const FormatException('offline');
    final q = options.queryParameters['q'] as String;
    return ResponseBody.fromString(
      jsonEncode({
        'hits': [
          if ('anna'.startsWith(q))
            {
              'id': 'a',
              'username': 'Anna Berg',
              'preferred_username': 'anna',
              'is_local': true,
              'domain': 'own.org',
            },
          if ('bob'.startsWith(q))
            {
              'id': 'b',
              'username': 'Bob',
              'preferred_username': 'bob',
              'is_local': false,
              'domain': 'x.org',
            },
        ],
      }),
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

class _SignedOut extends Auth {
  @override
  Future<UserEntity?> build() async => null;
}

void main() {
  late _Engine engine;
  late _Adapter server;

  setUp(() {
    engine = _Engine();
    server = _Adapter();
    debugEditorControllerFactory = () => engine;
    debugAvatarImageProviderFactory = NetworkImage.new;
  });
  tearDown(() {
    debugEditorControllerFactory = null;
    debugAvatarImageProviderFactory = null;
  });

  final bold = find.byTooltip('Bold');

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpEditor(WidgetTester tester) async {
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost/api/v1'))
      ..httpClientAdapter = server;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          apiProvider.overrideWith(() => _StubApi(dio)),
          authProvider.overrideWith(_SignedOut.new),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: WandererRichTextEditor(initialValue: '', onChanged: (_) {}),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('typing @ offers people instead of the toolbar', (tester) async {
    await pumpEditor(tester);
    expect(bold, findsOneWidget);

    engine.show(['Hi @an']);
    await settle(tester);

    expect(server.queries.single, {'q': 'an', 'includeSelf': false});
    expect(find.text('Anna Berg'), findsOneWidget);
    expect(find.text('@anna'), findsOneWidget);
    expect(bold, findsNothing);
  });

  testWidgets('choosing someone replaces what was typed', (tester) async {
    await pumpEditor(tester);
    engine.show(['Hi @bo']);
    await settle(tester);
    expect(find.text('@bob@x.org'), findsOneWidget);
    await tester.tap(find.text('Bob'));
    await settle(tester);

    expect(engine.inserted, [
      '{from: 4, to: 7} '
          '<a href="/profile/@bob@x.org" class="mention">@bob@x.org</a> ',
    ]);
  });

  testWidgets('no second space is added in front of one', (tester) async {
    await pumpEditor(tester);
    engine.show(['@an there'], cursor: 4);
    await settle(tester);
    await tester.tap(find.text('Anna Berg'));
    await settle(tester);
    expect(engine.inserted.single, endsWith('@anna</a>'));
  });

  testWidgets('closing brings the toolbar back until the next @', (
    tester,
  ) async {
    await pumpEditor(tester);
    engine.show(['@a']);
    await settle(tester);
    await tester.tap(find.byTooltip('Close'));
    await settle(tester);
    expect(bold, findsOneWidget);

    engine.show(['@an']);
    await settle(tester);
    expect(find.text('Anna Berg'), findsNothing);

    engine.show(['@an @a']);
    await settle(tester);
    expect(find.text('Anna Berg'), findsOneWidget);
  });

  testWidgets('the toolbar stays when nobody matches or while offline', (
    tester,
  ) async {
    await pumpEditor(tester);
    engine.show(['@nobody']);
    await settle(tester);
    expect(bold, findsOneWidget);

    server.offline = true;
    engine.show(['@an']);
    await settle(tester);
    expect(bold, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
