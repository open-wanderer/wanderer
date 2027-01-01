// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'elevation_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Records ([elevationCorrectionKey]) whose correction request is running.
/// `keepAlive` so the busy state survives the menu that started it, and every
/// menu showing the same record sees it.

@ProviderFor(ElevationCorrectionsInFlight)
final elevationCorrectionsInFlightProvider =
    ElevationCorrectionsInFlightProvider._();

/// Records ([elevationCorrectionKey]) whose correction request is running.
/// `keepAlive` so the busy state survives the menu that started it, and every
/// menu showing the same record sees it.
final class ElevationCorrectionsInFlightProvider
    extends $NotifierProvider<ElevationCorrectionsInFlight, Set<String>> {
  /// Records ([elevationCorrectionKey]) whose correction request is running.
  /// `keepAlive` so the busy state survives the menu that started it, and every
  /// menu showing the same record sees it.
  ElevationCorrectionsInFlightProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'elevationCorrectionsInFlightProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$elevationCorrectionsInFlightHash();

  @$internal
  @override
  ElevationCorrectionsInFlight create() => ElevationCorrectionsInFlight();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<String> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<String>>(value),
    );
  }
}

String _$elevationCorrectionsInFlightHash() =>
    r'0adf79a2082fb8e4ababf6ca64292b409747ae42';

/// Records ([elevationCorrectionKey]) whose correction request is running.
/// `keepAlive` so the busy state survives the menu that started it, and every
/// menu showing the same record sees it.

abstract class _$ElevationCorrectionsInFlight extends $Notifier<Set<String>> {
  Set<String> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<String>, Set<String>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<String>, Set<String>>,
              Set<String>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
