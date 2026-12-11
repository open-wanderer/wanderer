import 'package:wanderer/components/map/map_ui_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/base/platform_view_pop_guard.dart';
import 'package:wanderer/components/base/wanderer_attribution.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/util/region/proxy_style_rewriter.dart';

/// A lightweight, trail-agnostic native MapLibre GL map host.
///
/// Renders the basemap from [mapStyleJsonProvider] and swaps light/dark
/// styles live via [ml.MapController.setStyle] (mirrors `TrailMap`'s
/// style-swap pattern), but carries none of `TrailMap`'s single-trail
/// surface: no `Trail` param, no bounds-fit-on-init. Bounds/camera work stays
/// imperative in each caller's `onStyleLoaded` — this host only exposes the
/// seams (`layers`, `children`, `onStyleLoaded`, `onMapEvent`, `onMapCreated`)
/// callers build on.
///
/// Used by `list_detail_map_screen.dart`, `list_detail_screen.dart`'s
/// `_ListMap`, and `map_screen.dart` — screens that render N trails
/// (or none) rather than a single trail's track.
class TrailCollectionMap extends ConsumerStatefulWidget {
  /// Set when this map is mounted inside a scrolling parent.
  ///
  /// Selects the Android platform-view composition mode — see the build site.
  /// Init-only: it is read once, when the native view is created, so flipping
  /// it on a live map has no effect.
  final bool embedded;
  final ml.Geographic? initCenter;
  final double? initZoom;
  final bool disabled;
  final void Function(ml.MapController controller)? onMapCreated;
  final void Function(ml.StyleController style)? onStyleLoaded;
  final void Function(ml.MapEvent event)? onMapEvent;

  /// Declarative style layers (e.g. [ml.PolylineLayer]) forwarded to
  /// [ml.MapLibreMap.layers]. Note: despite the name, [ml.MapLibreMap.layers]
  /// is typed `List<Layer>` (native style-layer builders), not Flutter
  /// widgets — distinct from [children] below.
  final List<ml.Layer>? layers;
  final List<Widget>? children;

  /// Reloads the style when the connection returns, so that tiles which failed
  /// meanwhile are requested again. The camera stays where it is.
  ///
  /// A style load drops every layer added at runtime and calls
  /// [onStyleLoaded] again. Leave this off for a caller that adds its layers
  /// only once.
  final bool reloadOnReconnect;

  const TrailCollectionMap({
    super.key,
    this.initCenter,
    this.initZoom,
    this.disabled = false,
    this.embedded = false,
    this.onMapCreated,
    this.onStyleLoaded,
    this.onMapEvent,
    this.layers,
    this.children,
    this.reloadOnReconnect = false,
  });

  @override
  ConsumerState<TrailCollectionMap> createState() => _TrailCollectionMapState();
}

class _TrailCollectionMapState extends ConsumerState<TrailCollectionMap>
    with PlatformViewPopGuard<TrailCollectionMap> {
  ml.MapController? _controller;

  /// Buffers a style-loaded event that arrives before [_controller] is set.
  /// The native platform channel does not always fire `onMapCreated` before
  /// `onStyleLoaded` despite the package docs implying that order — callers
  /// that call back into [ml.MapController] from `onStyleLoaded` (e.g.
  /// `fitBounds`) would silently no-op on a still-null controller otherwise.
  ml.StyleController? _pendingStyle;

  /// The style from [mapStyleJsonProvider] that is on the map, without the
  /// bounds [_worldBounds] may add. Cached so a provider refresh (e.g. a theme
  /// toggle) never drops us back to the loading state and remounts the map —
  /// the live swap goes through [ml.MapController.setStyle] instead (mirrors
  /// `TrailMap`'s approach).
  String? _lastStyleJson;

  /// Whether the style on the map is the [withWorldBounds] variant of
  /// [_lastStyleJson]. Flips on every reload, so each reload differs from the
  /// style it replaces.
  bool _worldBounds = false;

  bool _reloading = false;

  /// Cached [ml.MapOptions] + the `disabled` value it was built for --
  /// see the build-site comment.
  ml.MapOptions? _mapOptions;
  bool? _mapOptionsDisabled;

  @override
  Widget build(BuildContext context) {
    // Live style swap: when the style JSON changes (theme toggle), swap the
    // style in place on the already-mounted map — no remount, no flash.
    ref.listen(mapStyleJsonProvider, (_, _) => _swapStyle());

    ref.listen(onlineStatusProvider, (previous, online) {
      if (widget.reloadOnReconnect && previous == false && online) {
        _reloadStyle();
      }
    });

    final baseAsync = ref.watch(mapStyleJsonProvider);
    final baseJson = baseAsync.value;
    final error = baseAsync.error;

    // No offline branch here — baseJson IS the style.
    if (baseJson == null) {
      if (error != null) {
        return Center(child: Text(error.toString()));
      }
      return ColoredBox(color: Theme.of(context).colorScheme.surface);
    }

    _lastStyleJson ??= baseJson;
    return _buildMap(context, baseJson);
  }

  void _setStyle(ml.MapController controller) {
    final json = _lastStyleJson!;
    controller.setStyle(_worldBounds ? withWorldBounds(json) : json);
  }

  void _swapStyle() {
    final controller = _controller;
    if (controller == null) return;
    final json = ref.read(mapStyleJsonProvider).value;
    if (json != null && json != _lastStyleJson) {
      _lastStyleJson = json;
      _setStyle(controller);
    }
  }

  Future<void> _reloadStyle() async {
    final controller = _controller;
    if (controller == null || _reloading) return;
    _reloading = true;
    try {
      // The proxy needs the server's tile addresses, or the reloaded tiles
      // would fail again.
      if (ref.read(mapStyleSourcesProvider).value == null) {
        ref.invalidate(mapStyleSourcesProvider);
        try {
          await ref
              .read(mapStyleSourcesProvider.future)
              .timeout(const Duration(seconds: 10));
        } catch (_) {}
      }
      if (!mounted || _controller != controller) return;
      _worldBounds = !_worldBounds;
      _setStyle(controller);
    } finally {
      _reloading = false;
    }
  }

  Widget _buildMap(BuildContext context, String styleJson) {
    // See [PlatformViewPopGuard] — drop the native surface as the pop begins
    // so it cannot outlive the transition.
    if (platformViewPopping) {
      return ColoredBox(color: Theme.of(context).colorScheme.surface);
    }

    // Cached on the `disabled` flip — see TrailMap's identical cache for why
    // (MapOptions has no value equality; a fresh instance per build
    // re-issues the plugin's option JNI setters on every rebuild).
    if (_mapOptions == null || _mapOptionsDisabled != widget.disabled) {
      _mapOptionsDisabled = widget.disabled;
      _mapOptions = ml.MapOptions(
        initStyle: styleJson,
        initCenter: widget.initCenter ?? const ml.Geographic(lat: 0, lon: 0),
        initZoom: widget.initZoom ?? 3,
        gestures: widget.disabled
            ? const ml.MapGestures.none()
            : const ml.MapGestures.all(),
        androidForegroundLoadColor: Theme.of(context).colorScheme.surface,
        // See TrailMap for why an interactive map takes SurfaceView + `hc`
        // and an embedded one takes TextureView + `tlhc_hc`.
        androidTextureMode: widget.embedded,
        androidMode: widget.embedded
            ? ml.AndroidPlatformViewMode.tlhc_hc
            : ml.AndroidPlatformViewMode.hc,
      );
    }

    return ml.MapLibreMap(
      options: _mapOptions!,
      onMapCreated: (controller) {
        _controller = controller;
        _worldBounds = false;
        widget.onMapCreated?.call(controller);
        final pending = _pendingStyle;
        if (pending != null) {
          _pendingStyle = null;
          widget.onStyleLoaded?.call(pending);
        }
      },
      onStyleLoaded: (style) {
        if (_controller == null) {
          _pendingStyle = style;
          return;
        }
        widget.onStyleLoaded?.call(style);
      },
      onEvent: (event) => widget.onMapEvent?.call(event),
      layers: widget.layers ?? const [],
      children:
          widget.children ??
          const [WandererMapScalebar(), WandererAttribution()],
    );
  }
}
