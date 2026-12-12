import 'package:maplibre/maplibre.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'map_viewport_provider.g.dart';

/// The area the map tab shows when its camera last stopped.
class MapViewport {
  const MapViewport({required this.bounds, required this.zoom});

  final LngLatBounds bounds;
  final double zoom;
}

/// Written on every camera idle, whether the connection is up or not, so that
/// a source that takes over on a connection change has an area to draw
/// without waiting for the camera to move.
@Riverpod(keepAlive: true)
class MapViewportNotifier extends _$MapViewportNotifier {
  @override
  MapViewport? build() => null;

  void set(LngLatBounds bounds, double zoom) {
    state = MapViewport(bounds: bounds, zoom: zoom);
  }
}
