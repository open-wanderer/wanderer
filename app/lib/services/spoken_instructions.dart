import 'dart:async';

import 'package:wanderer/services/speech_engine.dart';
import 'package:wanderer/util/route/spoken_text.dart';

/// What a sentence is about, so that one can be silenced without the other.
enum SpeechKind { start, turn, offRoute, arrival }

/// What is being said while navigating: the latest sentence wins, and one that
/// cannot be said is made up for by the caller.
class SpokenInstructions {
  SpokenInstructions({
    required SpeechEngine engine,
    required this.isEnabled,
    bool muted = false,
  }) : _engine = engine,
       _muted = muted;

  final SpeechEngine _engine;

  /// The setting, as opposed to muting this navigation.
  final bool Function() isEnabled;

  bool _muted;
  bool _disposed = false;

  /// Counts the sentences, so that a late timer or answer of the engine can tell
  /// that it no longer applies.
  int _sentence = 0;
  SpeechKind? _kind;
  Timer? _timer;

  bool get isOn => isEnabled() && !_muted;

  /// Whether nothing has been said, or silenced, so far.
  bool get isUnused => _sentence == 0;

  bool get muted => _muted;
  set muted(bool value) {
    _muted = value;
    if (value) stop();
  }

  /// Says [text] after [delay]. [onFailed] runs if the voice cannot say it,
  /// which includes a null [text], and the sentence still applies then.
  ///
  /// Returns at once and never throws: it is called from the position handler.
  void say(
    SpeechKind kind,
    SpokenText? text, {
    Duration delay = Duration.zero,
    void Function()? onFailed,
  }) {
    if (_disposed || !isOn) return;
    _timer?.cancel();
    final sentence = ++_sentence;
    _kind = kind;

    // The sentence being said is outdated, also while the new one waits. A new
    // one that starts at once replaces it without letting other audio back up.
    if (text == null || delay > Duration.zero) unawaited(_engine.stop());

    if (text == null) {
      _failed(onFailed);
    } else if (delay > Duration.zero) {
      _timer = Timer(delay, () => unawaited(_speak(sentence, text, onFailed)));
    } else {
      unawaited(_speak(sentence, text, onFailed));
    }
  }

  /// Says [text] unless another sentence is being said or waits for its delay.
  void sayIfQuiet(SpeechKind kind, SpokenText text) {
    if (_disposed || !isOn || (_timer?.isActive ?? false)) return;
    unawaited(_speakIfQuiet(_sentence, kind, text));
  }

  Future<void> _speakIfQuiet(
    int sentence,
    SpeechKind kind,
    SpokenText text,
  ) async {
    try {
      final started = await _engine.speak(
        text.text,
        language: text.language,
        ifQuiet: true,
      );
      if (started && sentence == _sentence) _kind = kind;
    } catch (_) {
      // Left unsaid.
    }
  }

  /// Silences the sentence if it is of [kind].
  void cancel(SpeechKind kind) {
    if (_kind == kind) stop();
  }

  void stop() {
    if (_disposed) return;
    _sentence++;
    _kind = null;
    _timer?.cancel();
    unawaited(_engine.stop());
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sentence++;
    _timer?.cancel();
    unawaited(_engine.release());
  }

  Future<void> _speak(
    int sentence,
    SpokenText text,
    void Function()? onFailed,
  ) async {
    var started = false;
    try {
      started = await _engine.speak(text.text, language: text.language);
    } catch (_) {
      // Counts as a voice that cannot speak.
    }
    if (!started && sentence == _sentence) _failed(onFailed);
  }

  void _failed(void Function()? onFailed) {
    try {
      onFailed?.call();
    } catch (_) {
      // The position handler must go on.
    }
  }
}
