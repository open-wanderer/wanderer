import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tiptap_flutter/tiptap_flutter.dart';
import 'package:wanderer/components/base/wanderer_rich_text_editor.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/settings.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/routes/settings_account_screen.dart';
import 'package:wanderer/theme/theme.dart';

class _StubAuth extends Auth {
  @override
  Future<UserEntity?> build() async => UserEntity(
    id: 'user-test-id',
    collectionId: 'users',
    collectionName: 'users',
    actorId: 'actor-id',
    username: 'tester',
    preferredUsername: 'tester',
    email: 'tester@example.com',
    iri: 'https://example.com/u/tester',
    serverUrl: 'https://example.com',
    created: DateTime(2024),
    updated: DateTime(2024),
    avatar: null,
  );
}

class _Online extends OnlineStatus {
  @override
  bool build() => true;
}

/// Stores what the server would return: links get a `rel`.
class _Settings extends SettingsNotifier {
  final sent = <String?>[];
  // Created inside the test, or its fake clock would not run the answer.
  late final answer = Completer<void>();

  @override
  Settings? build() => const Settings(id: '1', bio: '<p>Hello</p>');

  @override
  Future<void> saveToServer(Settings settings) async {
    sent.add(settings.bio);
    await answer.future;
    state = settings.copyWith(
      bio: settings.bio?.replaceAll('">', '" rel="nofollow">'),
    );
  }
}

class _Engine extends Fake implements EditorController {
  final _states = StreamController<EditorStatePayload>.broadcast();
  String html = '';

  void edit(String value) {
    html = value;
    _states.add(EditorStatePayload.fromJson(const {}));
  }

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

void main() {
  const link = '<p><a href="https://x.org">x</a></p>';
  late List<_Engine> engines;
  late _Settings settings;
  late ProviderContainer container;

  setUp(() {
    engines = [];
    settings = _Settings();
    debugEditorControllerFactory = () {
      engines.add(_Engine());
      return engines.last;
    };
  });
  tearDown(() => debugEditorControllerFactory = null);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    container = ProviderContainer(
      overrides: [
        authProvider.overrideWith(_StubAuth.new),
        onlineStatusProvider.overrideWith(_Online.new),
        settingsProvider.overrideWith(() => settings),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.createTheme(Brightness.light),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsAccountScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  final button = find.byType(ElevatedButton);
  bool enabled(WidgetTester tester) =>
      tester.widget<ElevatedButton>(button).onPressed != null;
  final spinner = find.descendant(
    of: button,
    matching: find.byType(CircularProgressIndicator),
  );
  List<ToastType> toasts() => [
    for (final toast in container.read(toastProvider)) toast.type,
  ];

  testWidgets('saving shows progress, then confirms and disables the button', (
    tester,
  ) async {
    await pumpScreen(tester);
    expect(enabled(tester), isFalse);

    engines.single.edit(link);
    await settle(tester);
    expect(enabled(tester), isTrue);

    await tester.tap(button);
    await settle(tester);
    expect(spinner, findsOneWidget);
    expect(enabled(tester), isFalse);
    expect(toasts(), isEmpty);

    settings.answer.complete();
    await settle(tester);
    expect(spinner, findsNothing);
    expect(enabled(tester), isFalse);
    expect(toasts(), [ToastType.success]);
    expect(settings.sent, [link]);
    expect(engines, hasLength(1), reason: 'the editor must not be reset');

    // Further edits can be saved.
    engines.single.edit('<p>More</p>');
    await settle(tester);
    expect(enabled(tester), isTrue);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('text typed while saving can still be saved', (tester) async {
    await pumpScreen(tester);
    engines.single.edit(link);
    await settle(tester);
    await tester.tap(button);
    await settle(tester);
    engines.single.edit('<p>More</p>');
    await settle(tester);
    settings.answer.complete();
    await settle(tester);
    expect(enabled(tester), isTrue);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a failed save says so and can be repeated', (tester) async {
    await pumpScreen(tester);
    engines.single.edit(link);
    await settle(tester);
    await tester.tap(button);
    settings.answer.completeError(Exception('500'));
    await settle(tester);
    expect(toasts(), [ToastType.error]);
    expect(enabled(tester), isTrue);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the app bar keeps its color when scrolling', (tester) async {
    tester.view.physicalSize = const Size(400, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpScreen(tester);
    Material bar() => tester.widget<Material>(
      find
          .descendant(of: find.byType(AppBar), matching: find.byType(Material))
          .first,
    );
    final color = bar().color;
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await settle(tester);
    expect(bar().elevation, 0);
    expect(bar().color, color);
  });
}
