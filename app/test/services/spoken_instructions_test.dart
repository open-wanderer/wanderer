import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/services/speech_engine.dart';
import 'package:wanderer/services/spoken_instructions.dart';
import 'package:wanderer/util/route/spoken_text.dart';

const _delay = Duration(seconds: 2);
const SpokenText _first = (text: 'first', language: 'en');
const SpokenText _second = (text: 'second', language: 'en');

class _Engine implements SpeechEngine {
  final log = <String>[];

  /// What `speak` answers: a value, a future or an exception to throw.
  FutureOr<bool> Function() answer = () => true;

  @override
  Future<bool> prepare(String language) async => true;

  @override
  Future<bool> speak(
    String text, {
    required String language,
    bool ifQuiet = false,
  }) {
    log.add('speak $text${ifQuiet ? ' if quiet' : ''}');
    return Future.value(answer());
  }

  @override
  Future<void> stop() async => log.add('stop');

  @override
  Future<void> release() async => log.add('release');
}

void main() {
  late _Engine engine;
  late bool enabled;
  late int fallbacks;

  setUp(() {
    engine = _Engine();
    enabled = true;
    fallbacks = 0;
  });

  SpokenInstructions voice({bool muted = false}) => SpokenInstructions(
    engine: engine,
    isEnabled: () => enabled,
    muted: muted,
  );

  void fallback() => fallbacks++;

  testWidgets('says nothing and falls back on nothing when off or muted', (
    tester,
  ) async {
    final muted = voice(muted: true);
    expect(muted.isOn, isFalse);
    muted.say(SpeechKind.turn, _first, onFailed: fallback);
    muted.say(SpeechKind.turn, null, onFailed: fallback);

    enabled = false;
    final off = voice();
    expect(off.isOn, isFalse);
    off.say(SpeechKind.turn, _first, onFailed: fallback);
    off.say(SpeechKind.turn, null, onFailed: fallback);
    await tester.pump(_delay);

    expect(engine.log, isEmpty);
    expect(fallbacks, 0);
  });

  testWidgets('a new sentence replaces the old one', (tester) async {
    final v = voice();
    v.say(SpeechKind.turn, _first);
    v.say(SpeechKind.turn, _second);

    expect(engine.log, ['speak first', 'speak second']);
  });

  testWidgets('also one that still waits for its delay', (tester) async {
    final v = voice();
    v.say(SpeechKind.turn, _first, delay: _delay);
    engine.log.clear();
    v.say(SpeechKind.turn, _second);
    await tester.pump(_delay * 2);

    expect(engine.log, ['speak second']);
  });

  testWidgets('waits for the delay, silent until then', (tester) async {
    final v = voice();
    v.say(SpeechKind.turn, _first);
    engine.log.clear();
    v.say(SpeechKind.turn, _second, delay: _delay);

    await tester.pump(_delay - const Duration(milliseconds: 1));
    expect(engine.log, ['stop']);
    await tester.pump(const Duration(milliseconds: 1));
    expect(engine.log, ['stop', 'speak second']);
  });

  testWidgets('without text it stops and falls back', (tester) async {
    final v = voice();
    v.say(SpeechKind.turn, _first);
    engine.log.clear();
    v.say(SpeechKind.turn, null, onFailed: fallback);
    await tester.pump(_delay);

    expect(engine.log, ['stop']);
    expect(fallbacks, 1);
  });

  testWidgets('cancelling one kind leaves the other', (tester) async {
    final v = voice();
    v.say(SpeechKind.offRoute, _first, delay: _delay);
    v.cancel(SpeechKind.turn);
    await tester.pump(_delay);
    expect(engine.log.last, 'speak first');

    v.say(SpeechKind.turn, _second, delay: _delay);
    v.cancel(SpeechKind.offRoute);
    await tester.pump(_delay);
    expect(engine.log.last, 'speak second');

    engine.log.clear();
    v.cancel(SpeechKind.turn);
    expect(engine.log, ['stop']);
  });

  testWidgets('falls back once when the voice cannot speak', (tester) async {
    final v = voice();
    engine.answer = () => false;
    v.say(SpeechKind.turn, _first, onFailed: fallback);
    await tester.pump();
    expect(fallbacks, 1);

    engine.answer = () => throw Exception('broken');
    v.say(SpeechKind.turn, _second, onFailed: fallback);
    await tester.pump();
    expect(fallbacks, 2);
  });

  testWidgets('does not fall back for a sentence that no longer applies', (
    tester,
  ) async {
    final endings = <String, void Function(SpokenInstructions)>{
      'replaced': (v) => v.say(SpeechKind.turn, _second),
      'cancelled': (v) => v.cancel(SpeechKind.turn),
      'stopped': (v) => v.stop(),
      'muted': (v) => v.muted = true,
      'disposed': (v) => v.dispose(),
    };
    for (final MapEntry(key: name, value: end) in endings.entries) {
      final v = voice();
      final answer = Completer<bool>();
      engine.answer = () => answer.future;
      v.say(SpeechKind.turn, _first, onFailed: fallback);

      engine.answer = () => true;
      end(v);
      answer.complete(false);
      await tester.pump();

      expect(fallbacks, 0, reason: name);
    }
  });

  testWidgets('stopping during the delay means never', (tester) async {
    final v = voice();
    v.say(SpeechKind.turn, _first, delay: _delay);
    v.stop();
    await tester.pump(_delay * 2);

    expect(engine.log, isNot(contains('speak first')));
  });

  testWidgets('muting silences at once, and unmuting repeats nothing', (
    tester,
  ) async {
    final v = voice();
    v.say(SpeechKind.turn, _first);
    v.muted = true;
    expect(engine.log, ['speak first', 'stop']);
    expect(v.muted, isTrue);

    v.muted = false;
    await tester.pump(_delay);
    expect(engine.log, ['speak first', 'stop']);
    expect(v.isOn, isTrue);
  });

  testWidgets('says nothing after dispose, and frees the engine', (
    tester,
  ) async {
    final v = voice();
    v.say(SpeechKind.turn, _first, delay: _delay);
    v.dispose();
    v.say(SpeechKind.turn, _second, onFailed: fallback);
    v.say(SpeechKind.turn, null, onFailed: fallback);
    await tester.pump(_delay * 2);

    expect(engine.log, ['stop', 'release']);
    expect(fallbacks, 0);
  });

  testWidgets('if quiet, a waiting sentence goes first', (tester) async {
    final v = voice();
    v.say(SpeechKind.turn, _first, delay: _delay);
    v.sayIfQuiet(SpeechKind.turn, _second);
    await tester.pump(_delay);
    expect(engine.log, ['stop', 'speak first']);

    v.sayIfQuiet(SpeechKind.turn, _second);
    expect(engine.log.last, 'speak second if quiet');
  });

  testWidgets('if quiet, only a sentence that was said can be cancelled', (
    tester,
  ) async {
    final v = voice();
    v.say(SpeechKind.offRoute, _first);
    engine.answer = () => false;
    v.sayIfQuiet(SpeechKind.turn, _second);
    await tester.pump();
    v.cancel(SpeechKind.turn);
    expect(engine.log, isNot(contains('stop')));

    engine.answer = () => true;
    v.sayIfQuiet(SpeechKind.turn, _second);
    await tester.pump();
    v.cancel(SpeechKind.turn);
    expect(engine.log.last, 'stop');
  });

  testWidgets('if quiet, says nothing when muted or disposed', (tester) async {
    voice(muted: true).sayIfQuiet(SpeechKind.turn, _first);
    final v = voice()..dispose();
    v.sayIfQuiet(SpeechKind.turn, _first);
    expect(engine.log, ['release']);
  });

  testWidgets('is unused until something is said or silenced', (tester) async {
    expect(voice().isUnused, isTrue);
    expect((voice()..say(SpeechKind.turn, _first)).isUnused, isFalse);
    // A pause before the first sentence.
    expect((voice()..stop()).isUnused, isFalse);
  });

  testWidgets('a failing fallback does not reach the caller', (tester) async {
    final v = voice();
    expect(
      () => v.say(SpeechKind.turn, null, onFailed: () => throw Exception('x')),
      returnsNormally,
    );
  });
}
