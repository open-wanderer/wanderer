// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'map_viewport_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Written on every camera idle, whether the connection is up or not, so that
/// a source that takes over on a connection change has an area to draw
/// without waiting for the camera to move.

@ProviderFor(MapViewportNotifier)
final mapViewportProvider = MapViewportNotifierProvider._();

/// Written on every camera idle, whether the connection is up or not, so that
/// a source that takes over on a connection change has an area to draw
/// without waiting for the camera to move.
final class MapViewportNotifierProvider
    extends $NotifierProvider<MapViewportNotifier, MapViewport?> {
  /// Written on every camera idle, whether the connection is up or not, so that
  /// a source that takes over on a connection change has an area to draw
  /// without waiting for the camera to move.
  MapViewportNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mapViewportProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mapViewportNotifierHash();

  @$internal
  @override
  MapViewportNotifier create() => MapViewportNotifier();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(MapViewport? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<MapViewport?>(value),
    );
  }
}

String _$mapViewportNotifierHash() =>
    r'08c31bfe546d13fd02179924ff4ba74209830b1b';

/// Written on every camera idle, whether the connection is up or not, so that
/// a source that takes over on a connection change has an area to draw
/// without waiting for the camera to move.

abstract class _$MapViewportNotifier extends $Notifier<MapViewport?> {
  MapViewport? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<MapViewport?, MapViewport?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<MapViewport?, MapViewport?>,
              MapViewport?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
