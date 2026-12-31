import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/speech_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Future<Object?> Function(MethodCall) answer;
  final engine = PlatformSpeechEngine();

  setUp(() {
    calls = [];
    answer = (_) async => true;
    messenger.setMockMethodCallHandler(speechChannel, (call) {
      calls.add(call);
      return answer(call);
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(speechChannel, null));

  Map<Object?, Object?> arguments(int call) =>
      calls[call].arguments as Map<Object?, Object?>;

  test('sends the text and the tags to look for a voice with', () async {
    expect(await engine.speak('Turn left', language: 'no'), isTrue);

    expect(calls.single.method, 'speak');
    expect(arguments(0)['text'], 'Turn left');
    expect(arguments(0)['tags'], containsAllInOrder(['nb-NO', 'nb']));
  });

  test('prepares a language, stops and releases', () async {
    expect(await engine.prepare('de'), isTrue);
    await engine.stop();
    await engine.release();

    expect(calls.map((call) => call.method), ['prepare', 'stop', 'release']);
    expect(arguments(0)['tags'], containsAllInOrder(['de-DE', 'de']));
  });

  test('cannot speak without a handler', () async {
    messenger.setMockMethodCallHandler(speechChannel, null);

    expect(await engine.prepare('de'), isFalse);
    expect(await engine.speak('Turn left', language: 'en'), isFalse);
    await expectLater(engine.stop(), completes);
    await expectLater(engine.release(), completes);
  });

  test('cannot speak when the platform throws', () async {
    answer = (_) async => throw PlatformException(code: 'broken');

    expect(await engine.prepare('de'), isFalse);
    expect(await engine.speak('Turn left', language: 'en'), isFalse);
    await expectLater(engine.stop(), completes);
    await expectLater(engine.release(), completes);
  });

  test('takes no answer for a no', () async {
    answer = (_) async => null;

    expect(await engine.prepare('de'), isFalse);
    expect(await engine.speak('Turn left', language: 'en'), isFalse);
  });

  test('does not ask for empty text', () async {
    expect(await engine.speak('', language: 'en'), isFalse);
    expect(calls, isEmpty);
  });

  testWidgets('gives up on a voice that does not start, and stops it', (
    tester,
  ) async {
    final never = Completer<Object?>();
    answer = (call) => call.method == 'speak' ? never.future : Future.value();

    bool? started;
    unawaited(
      engine.speak('Turn left', language: 'en').then((v) => started = v),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(started, isNull);

    await tester.pump(const Duration(seconds: 2));
    expect(started, isFalse);
    expect(calls.map((call) => call.method), ['speak', 'stop']);
  });
}
