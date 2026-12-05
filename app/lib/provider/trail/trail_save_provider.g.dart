// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'trail_save_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(TrailSave)
final trailSaveProvider = TrailSaveProvider._();

final class TrailSaveProvider extends $AsyncNotifierProvider<TrailSave, void> {
  TrailSaveProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'trailSaveProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$trailSaveHash();

  @$internal
  @override
  TrailSave create() => TrailSave();
}

String _$trailSaveHash() => r'64a4b4dac9946a445c84b11502d9fbbc3e1bd97b';

abstract class _$TrailSave extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
