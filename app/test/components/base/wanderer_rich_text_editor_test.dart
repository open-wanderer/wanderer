import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tiptap_flutter/tiptap_flutter.dart';
import 'package:wanderer/components/base/wanderer_rich_text_editor.dart';
import 'package:wanderer/i18n/app_localizations.dart';

class _FakeEditorController extends Fake implements EditorController {
  final _states = StreamController<EditorStatePayload>.broadcast();
  String html = '';

  void edit(String value) {
    html = value;
    _states.add(EditorStatePayload.fromJson(const {}));
  }

  /// Like the engine, wraps bare text in a paragraph and reports its initial
  /// state while it starts.
  @override
  Future<void> initialize({String? content, bool editable = true}) async {
    final value = content ?? '';
    edit(value.startsWith('<') ? value : '<p>$value</p>');
  }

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

void main() {
  late _FakeEditorController engine;
  late List<String> changes;
  late WandererRichTextEditorController reader;

  setUp(() {
    engine = _FakeEditorController();
    changes = [];
    reader = WandererRichTextEditorController();
    debugEditorControllerFactory = () => engine;
  });
  tearDown(() => debugEditorControllerFactory = null);

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  Future<void> pumpEditor(WidgetTester tester, String initialValue) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: WandererRichTextEditor(
            initialValue: initialValue,
            onChanged: changes.add,
            controller: reader,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  for (final initial in ['', '<p></p>', 'plain text', '<p>Hello</p>']) {
    testWidgets('untouched with "$initial" reports no change', (tester) async {
      await pumpEditor(tester, initial);
      expect(changes, isEmpty);
    });
  }

  testWidgets('reports edits, and an emptied document as an empty string', (
    tester,
  ) async {
    await pumpEditor(tester, '');
    engine.edit('<p>Hello</p>');
    await settle(tester);
    engine.edit('<p></p>');
    await settle(tester);

    expect(changes, ['<p>Hello</p>', '']);
    expect(await reader.readHtml(), '');
  });
}
