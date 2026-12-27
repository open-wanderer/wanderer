import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/region/tile_proxy_provider.dart';
import 'package:wanderer/services/map_source_persistence.dart';
import 'package:wanderer/util/region/proxy_style_rewriter.dart';

part 'map_style_json_provider.g.dart';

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
@Riverpod(keepAlive: true)
Future<String> mapStyleJson(Ref ref) async {
  final dark =
      effectiveBrightness(ref.watch(themeModeProvider)) == Brightness.dark;
  final proxyBaseUrl = ref.watch(tileProxyBaseUrlProvider);

  final sources = ref.read(mapStyleSourcesProvider.future)..ignore();
  if (readPersistedMapStyleSources(ref.read(objectBoxProvider)) == null) {
    // Without an upstream address the proxy answers the first tiles with 503,
    // and MapLibre does not ask for them again.
    try {
      await sources.timeout(_firstStartSourcesWait);
    } catch (_) {}
  }

  final raw = await rootBundle.loadString(
    dark ? 'assets/map/wanderer_dark.json' : 'assets/map/wanderer_light.json',
  );
  return jsonEncode(
    rewriteStyleForProxy(
      jsonDecode(raw) as Map<String, dynamic>,
      proxyBaseUrl: proxyBaseUrl,
      dark: dark,
    ),
  );
}

const _firstStartSourcesWait = Duration(seconds: 10);

/// Resolves the effective [Brightness] for a given [ThemeMode], falling back
/// to the platform's current brightness when the mode is [ThemeMode.system].
Brightness effectiveBrightness(ThemeMode mode) {
  if (mode == ThemeMode.dark) return Brightness.dark;
  if (mode == ThemeMode.light) return Brightness.light;
  return WidgetsBinding.instance.platformDispatcher.platformBrightness;
}
