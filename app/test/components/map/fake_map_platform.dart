// A MapLibre platform for widget tests, which have no native map. Records what
// a screen asks of the map (style swaps, camera moves) and lets a test send map
// events.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:maplibre_platform_interface/maplibre_platform_interface.dart'
    as mpi;

/// Remembers which sources and layers were added to the current style.
class FakeMapStyle extends ml.StyleController {
  final sourceIds = <String>[];
  final layerIds = <String>[];

  /// Like a native style load, a new style starts without them.
  void clear() {
    sourceIds.clear();
    layerIds.clear();
  }

  @override
  Future<void> addSource(ml.Source source) async => sourceIds.add(source.id);

  @override
  Future<void> addLayer(
    ml.StyleLayer layer, {
    String? belowLayerId,
    String? aboveLayerId,
    int? atIndex,
  }) async => layerIds.add(layer.id);

  @override
  Future<void> updateGeoJsonSource({
    required String id,
    required String data,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeMapState extends mpi.MapLibreMapState {
  final fakeStyle = FakeMapStyle();

  /// Every style handed to [setStyle], in order.
  final styles = <String>[];

  /// Name of every camera method that was called, in order.
  final cameraCalls = <String>[];

  ml.MapCamera cameraNow = const ml.MapCamera(
    center: ml.Geographic(lat: 47, lon: 11),
    zoom: 9,
    bearing: 30,
    pitch: 20,
  );

  ml.LngLatBounds visibleRegion = const ml.LngLatBounds(
    longitudeWest: 10,
    longitudeEast: 12,
    latitudeSouth: 46,
    latitudeNorth: 48,
  );

  @override
  ml.StyleController? get style => fakeStyle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onMapCreated?.call(this);
      widget.onStyleLoaded?.call(fakeStyle);
    });
  }

  @override
  Widget buildPlatformWidget(BuildContext context) => const SizedBox.expand();

  /// Sends a native map event to the screen.
  void emit(ml.MapEvent event) => widget.onEvent?.call(event);

  /// Like the native map, a new style drops what was added at runtime and
  /// reports itself as loaded.
  @override
  void setStyle(String style) {
    styles.add(style);
    fakeStyle.clear();
    scheduleMicrotask(() {
      if (mounted) widget.onStyleLoaded?.call(fakeStyle);
    });
  }

  @override
  ml.MapCamera getCamera() => cameraNow;

  @override
  ml.LngLatBounds getVisibleRegion() => visibleRegion;

  @override
  Future<void> moveCamera({
    ml.Geographic? center,
    double? zoom,
    double? bearing,
    double? pitch,
    EdgeInsets padding = EdgeInsets.zero,
  }) async => cameraCalls.add('moveCamera');

  @override
  Future<void> animateCamera({
    ml.Geographic? center,
    double? zoom,
    double? bearing,
    double? pitch,
    Duration nativeDuration = const Duration(seconds: 2),
    double webSpeed = 1.2,
    Duration? webMaxDuration,
    EdgeInsets padding = EdgeInsets.zero,
  }) async => cameraCalls.add('animateCamera');

  @override
  Future<void> fitBounds({
    required ml.LngLatBounds bounds,
    double? bearing,
    double? pitch,
    Duration nativeDuration = const Duration(seconds: 2),
    double webSpeed = 1.2,
    Duration? webMaxDuration,
    Offset offset = Offset.zero,
    double webMaxZoom = double.maxFinite,
    bool webLinear = false,
    EdgeInsets padding = EdgeInsets.zero,
  }) async => cameraCalls.add('fitBounds');

  @override
  List<ml.RenderedFeature> featuresAtPoint(
    Offset point, {
    List<String>? layerIds,
  }) => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Replaces the native map for the current test. Every [ml.MapLibreMap] that
/// gets built becomes a [FakeMapState] in [created].
class FakeMapPlatform extends mpi.MapLibrePlatform {
  final created = <FakeMapState>[];

  /// The map that was built last.
  FakeMapState get map => created.last;

  @override
  mpi.MapLibreMapState createWidgetState() {
    final state = FakeMapState();
    created.add(state);
    return state;
  }

  /// Installs a fresh platform and puts the previous one back after the test.
  static FakeMapPlatform install() {
    final previous = mpi.MapLibrePlatform.instance;
    final platform = FakeMapPlatform();
    mpi.MapLibrePlatform.instance = platform;
    addTearDown(() => mpi.MapLibrePlatform.instance = previous);
    return platform;
  }
}
