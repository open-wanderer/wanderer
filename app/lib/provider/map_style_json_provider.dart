import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/map_style_sources.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/platform_brightness_provider.dart';
import 'package:wanderer/provider/region/tile_proxy_provider.dart';
import 'package:wanderer/util/map/contour_tile.dart';

part 'map_style_json_provider.g.dart';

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
@Riverpod(keepAlive: true)
Future<String> mapStyleJson(Ref ref) async {
  final brightness = switch (ref.watch(themeModeProvider)) {
    ThemeMode.dark => Brightness.dark,
    ThemeMode.light => Brightness.light,
    ThemeMode.system => ref.watch(platformBrightnessProvider),
  };
  // Watched before the first await, like the theme.
  final unit = ref.watch(unitProvider);
  final proxyBaseUrl = ref.watch(tileProxyBaseUrlProvider);
  final sources = await ref.watch(mapStyleSourcesProvider.future);
  final assetPath = brightness == Brightness.dark
      ? 'assets/map/wanderer_dark.json'
      : 'assets/map/wanderer_light.json';

  return fillMapStyle(
    await rootBundle.loadString(assetPath),
    sources: sources,
    dark: brightness == Brightness.dark,
    proxyBaseUrl: proxyBaseUrl,
    unit: unit,
  );
}

/// Fills the sentinels of the style asset [template].
@visibleForTesting
String fillMapStyle(
  String template, {
  required MapStyleSources sources,
  required bool dark,
  required String proxyBaseUrl,
  required String unit,
}) {
  // spriteUrl is a theme-agnostic base (".../sprites/v4"); MapLibre resolves
  // "<sprite>@2x.png"/"<sprite>.json" etc. directly against it, so the
  // per-theme variant ("/light" or "/dark") must be appended here.
  final spriteVariant = dark ? 'dark' : 'light';
  // As the formatters read it: anything but metric is imperial.
  final contourUnit = unit == 'metric' ? 'metric' : 'imperial';

  return template
      .replaceAll('__TILE_URL__', sources.tileUrl)
      .replaceAll('__GLYPH_URL__', sources.glyphUrl)
      .replaceAll('__SPRITE_URL__', '${sources.spriteUrl}/$spriteVariant')
      .replaceAll('__DEM_URL__', '$proxyBaseUrl/dem/{z}/{x}/{y}.png')
      .replaceAll(
        '__CONTOUR_URL__',
        '$proxyBaseUrl/contour/$contourVersion/$contourUnit/{z}/{x}/{y}.pbf',
      );
}
