// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'map_style_json_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The app's single style-JSON provider. Loads the theme-appropriate
/// MapLibre style asset and substitutes the operator's
/// tile, glyph, and sprite endpoints from [mapStyleSourcesProvider], which
/// resolves from the network when reachable and from its persisted copy when
/// not — so this provider never blocks on connectivity.
///
/// Watches [themeModeProvider] and, while that follows the system,
/// [platformBrightnessProvider], so the provider re-runs on theme change,
/// enabling a live theme swap. It watches [unitProvider] too: contour lines are
/// in the user's unit.
///
/// The assets embed five unique sentinel tokens (`__TILE_URL__`,
/// `__GLYPH_URL__`, `__SPRITE_URL__`, `__DEM_URL__`, `__CONTOUR_URL__`); a
/// plain [String.replaceAll] on each is lossless because the tokens never
/// collide with legitimate style content.
/// The dark style loads its icons as a named sprite (`dark:arrow`): MapLibre
/// keeps icons by name, so with equal names a swapped map would go on showing
/// some of the other theme's.
///
/// The first three are always filled with the real operator values, even
/// though the composed style is subsequently rewritten to loopback URLs by
/// `rewriteStyleForProxy` — the operator values are exactly what the proxy
/// redirects a cache miss to.
///
/// Elevation and contours point at the tile proxy on every map, also on those
/// that are not rewritten: the proxy loads each elevation tile once for the
/// shading and the lines.

@ProviderFor(mapStyleJson)
final mapStyleJsonProvider = MapStyleJsonProvider._();

/// The app's single style-JSON provider. Loads the theme-appropriate
/// MapLibre style asset and substitutes the operator's
/// tile, glyph, and sprite endpoints from [mapStyleSourcesProvider], which
/// resolves from the network when reachable and from its persisted copy when
/// not — so this provider never blocks on connectivity.
///
/// Watches [themeModeProvider] and, while that follows the system,
/// [platformBrightnessProvider], so the provider re-runs on theme change,
/// enabling a live theme swap. It watches [unitProvider] too: contour lines are
/// in the user's unit.
///
/// The assets embed five unique sentinel tokens (`__TILE_URL__`,
/// `__GLYPH_URL__`, `__SPRITE_URL__`, `__DEM_URL__`, `__CONTOUR_URL__`); a
/// plain [String.replaceAll] on each is lossless because the tokens never
/// collide with legitimate style content.
/// The dark style loads its icons as a named sprite (`dark:arrow`): MapLibre
/// keeps icons by name, so with equal names a swapped map would go on showing
/// some of the other theme's.
///
/// The first three are always filled with the real operator values, even
/// though the composed style is subsequently rewritten to loopback URLs by
/// `rewriteStyleForProxy` — the operator values are exactly what the proxy
/// redirects a cache miss to.
///
/// Elevation and contours point at the tile proxy on every map, also on those
/// that are not rewritten: the proxy loads each elevation tile once for the
/// shading and the lines.

final class MapStyleJsonProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  /// The app's single style-JSON provider. Loads the theme-appropriate
  /// MapLibre style asset and substitutes the operator's
  /// tile, glyph, and sprite endpoints from [mapStyleSourcesProvider], which
  /// resolves from the network when reachable and from its persisted copy when
  /// not — so this provider never blocks on connectivity.
  ///
  /// Watches [themeModeProvider] and, while that follows the system,
  /// [platformBrightnessProvider], so the provider re-runs on theme change,
  /// enabling a live theme swap. It watches [unitProvider] too: contour lines are
  /// in the user's unit.
  ///
  /// The assets embed five unique sentinel tokens (`__TILE_URL__`,
  /// `__GLYPH_URL__`, `__SPRITE_URL__`, `__DEM_URL__`, `__CONTOUR_URL__`); a
  /// plain [String.replaceAll] on each is lossless because the tokens never
  /// collide with legitimate style content.
  /// The dark style loads its icons as a named sprite (`dark:arrow`): MapLibre
  /// keeps icons by name, so with equal names a swapped map would go on showing
  /// some of the other theme's.
  ///
  /// The first three are always filled with the real operator values, even
  /// though the composed style is subsequently rewritten to loopback URLs by
  /// `rewriteStyleForProxy` — the operator values are exactly what the proxy
  /// redirects a cache miss to.
  ///
  /// Elevation and contours point at the tile proxy on every map, also on those
  /// that are not rewritten: the proxy loads each elevation tile once for the
  /// shading and the lines.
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

String _$mapStyleJsonHash() => r'd90dccedc2c973af7b313fe6fa64159f122fff11';
