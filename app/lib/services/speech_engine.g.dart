// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'speech_engine.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(speechEngine)
final speechEngineProvider = SpeechEngineProvider._();

final class SpeechEngineProvider
    extends $FunctionalProvider<SpeechEngine, SpeechEngine, SpeechEngine>
    with $Provider<SpeechEngine> {
  SpeechEngineProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'speechEngineProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$speechEngineHash();

  @$internal
  @override
  $ProviderElement<SpeechEngine> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SpeechEngine create(Ref ref) {
    return speechEngine(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SpeechEngine value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SpeechEngine>(value),
    );
  }
}

String _$speechEngineHash() => r'4dce0127604246c270e46975aa38cf04b239ae5e';
