import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/util/language_tag.dart';

part 'speech_engine.g.dart';

/// The voice of the phone. None of these ever throws.
abstract interface class SpeechEngine {
  /// Loads the engine ahead of time. True if the phone has a voice for
  /// [language] that works offline.
  Future<bool> prepare(String language);

  /// Replaces whatever is being said. Completes with true once the voice has
  /// started, with false if it cannot speak.
  ///
  /// With [ifQuiet] a sentence being said goes on instead, and the answer is
  /// false.
  Future<bool> speak(
    String text, {
    required String language,
    bool ifQuiet = false,
  });

  Future<void> stop();

  /// Silences the voice and frees the engine. It loads again when needed.
  Future<void> release();
}

/// Name must match the one in SpeechChannel.kt and SpeechChannel.swift.
const speechChannel = MethodChannel('com.openwanderer.wanderer/speech');

const _prepareTimeout = Duration(seconds: 10);
const _speakTimeout = Duration(seconds: 5);
const _stopTimeout = Duration(seconds: 5);

class PlatformSpeechEngine implements SpeechEngine {
  List<String> _tags(String language) =>
      voiceTags(language, PlatformDispatcher.instance.locales);

  @override
  Future<bool> prepare(String language) async {
    try {
      final found = await speechChannel
          .invokeMethod<bool>('prepare', {'tags': _tags(language)})
          .timeout(_prepareTimeout);
      return found ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> speak(
    String text, {
    required String language,
    bool ifQuiet = false,
  }) async {
    if (text.isEmpty) return false;
    try {
      final started = await speechChannel
          .invokeMethod<bool>('speak', {
            'text': text,
            'tags': _tags(language),
            'ifQuiet': ifQuiet,
          })
          .timeout(_speakTimeout);
      return started ?? false;
    } on TimeoutException {
      // The fallback takes over now, so the voice must not start late.
      await stop();
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stop() => _tell('stop');

  @override
  Future<void> release() => _tell('release');

  Future<void> _tell(String method) async {
    try {
      await speechChannel.invokeMethod<void>(method).timeout(_stopTimeout);
    } catch (_) {
      // Nothing is being said by an engine that cannot be reached.
    }
  }
}

@Riverpod(keepAlive: true)
SpeechEngine speechEngine(Ref ref) => PlatformSpeechEngine();
