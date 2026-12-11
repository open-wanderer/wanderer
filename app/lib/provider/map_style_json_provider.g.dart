// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'map_style_json_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The app's single style-JSON provider, used by every map. Loads the
/// theme-appropriate MapLibre style asset and points tiles, glyphs and sprite
/// at the local tile proxy, which answers from downloaded regions and the
/// world archive and redirects the rest to the operator's servers.
///
/// Needs no network: the asset and the proxy address are local. The proxy
/// takes its upstream addresses from [mapStyleSourcesProvider], so that fetch
/// is started here but only awaited when no copy is stored yet, and then for
/// at most [_firstStartSourcesWait].
///
/// Watches [themeModeProvider] so the provider re-runs on theme change,
/// enabling a live theme swap.

@ProviderFor(mapStyleJson)
final mapStyleJsonProvider = MapStyleJsonProvider._();

/// The app's single style-JSON provider, used by every map. Loads the
/// theme-appropriate MapLibre style asset and points tiles, glyphs and sprite
/// at the local tile proxy, which answers from downloaded regions and the
/// world archive and redirects the rest to the operator's servers.
///
/// Needs no network: the asset and the proxy address are local. The proxy
/// takes its upstream addresses from [mapStyleSourcesProvider], so that fetch
/// is started here but only awaited when no copy is stored yet, and then for
/// at most [_firstStartSourcesWait].
///
/// Watches [themeModeProvider] so the provider re-runs on theme change,
/// enabling a live theme swap.

final class MapStyleJsonProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  /// The app's single style-JSON provider, used by every map. Loads the
  /// theme-appropriate MapLibre style asset and points tiles, glyphs and sprite
  /// at the local tile proxy, which answers from downloaded regions and the
  /// world archive and redirects the rest to the operator's servers.
  ///
  /// Needs no network: the asset and the proxy address are local. The proxy
  /// takes its upstream addresses from [mapStyleSourcesProvider], so that fetch
  /// is started here but only awaited when no copy is stored yet, and then for
  /// at most [_firstStartSourcesWait].
  ///
  /// Watches [themeModeProvider] so the provider re-runs on theme change,
  /// enabling a live theme swap.
  MapStyleJsonProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'mapStyleJsonProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$mapStyleJsonHash();

  @$internal
  @override
  $FutureProviderElement<String> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String> create(Ref ref) {
    return mapStyleJson(ref);
  }
}

String _$mapStyleJsonHash() => r'29a194eb6f153077a86eca0801df629b62644112';
