import 'dart:convert';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/components/base/wanderer_attribution.dart';
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/components/map/map_ui_controls.dart';
import 'package:wanderer/components/map/trail_layer.dart'
    show trailPolylineLayers;
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/util/map/reliable_fit_bounds.dart';
import 'package:wanderer/util/statistics_map.dart';

/// Below this zoom the map shows circles, from it on the routes. Not the user's
/// zoom for trail previews: a low one would leave nothing to see zoomed out,
/// where routes are too small.
const _kRoutesZoom = 11.0;

/// Zoom for a route without an extent.
const _kPointZoom = 13.0;

/// Drawn over the routes once per activity, so that a trail done more often
/// stands out more: darker on the light map, lighter on the dark one.
const _kRepeatColorLight = Color(0x4010163f);
const _kRepeatColorDark = Color(0x40dfe4ff);

/// A map of the activities' routes under a sheet with [slivers].
class StatisticsMapSheet extends ConsumerStatefulWidget {
  final StatisticsMapData data;
  final List<Widget> slivers;

  /// Whether a button brings the map back once the sheet covers it.
  final bool showMapButton;

  const StatisticsMapSheet({
    super.key,
    required this.data,
    required this.slivers,
    required this.showMapButton,
  });

  @override
  ConsumerState<StatisticsMapSheet> createState() => _StatisticsMapSheetState();
}

class _StatisticsMapSheetState extends ConsumerState<StatisticsMapSheet> {
  static const _mediumSize = 0.5;

  /// Handle and one row of filters.
  static const _minHeight = 76.0;

  final _sheetController = DraggableScrollableController();
  final _sheetSize = ValueNotifier<double>(_mediumSize);
  ScrollController? _sheetScrollController;

  ml.MapController? _controller;
  bool _styleLoaded = false;
  bool _opened = false;
  double _height = 0;

  /// The whole zoom level the circles were last computed for.
  int? _clusterZoom;

  /// The circles as GeoJSON features.
  List<Map<String, dynamic>> _circles = const [];

  @override
  void initState() {
    super.initState();
    _sheetController.addListener(
      () => _sheetSize.value = _sheetController.size,
    );
  }

  @override
  void didUpdateWidget(StatisticsMapSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.data == oldWidget.data) return;
    _updateClusters(force: true);
    _fit(widget.data.openingArea);
  }

  @override
  void dispose() {
    _sheetController.dispose();
    _sheetSize.dispose();
    super.dispose();
  }

  String _clustersAt(double zoom) {
    _clusterZoom = zoom.floor();
    // There are few enough to not limit them to the visible area.
    final collection = widget.data.index
        .query(west: -180, south: -90, east: 180, north: 90, zoom: zoom)
        .featureCollection;
    _circles = (collection['features']! as List).cast();
    return jsonEncode(collection);
  }

  void _updateClusters({bool force = false}) {
    final controller = _controller;
    final style = controller?.style;
    if (controller == null || style == null || !_styleLoaded) return;
    final zoom = controller.getCamera().zoom;
    if (!force && zoom.floor() == _clusterZoom) return;
    updateClusterSource(style, _clustersAt(zoom)).ignore();
  }

  Future<void> _onStyleLoaded(ml.StyleController style) async {
    final controller = _controller;
    if (controller == null) return;
    await addClusterLayers(
      style,
      _clustersAt(controller.getCamera().zoom),
      showSingles: true,
      maxZoom: _kRoutesZoom,
    );
    if (!mounted) return;
    _styleLoaded = true;
    // Not after a change of the theme, which loads another style.
    if (_opened) return;
    _opened = true;
    await _fit(widget.data.openingArea, opening: true);
  }

  Future<void> _fit(ml.LngLatBounds? bounds, {bool opening = false}) async {
    final controller = _controller;
    if (controller == null || !_styleLoaded || bounds == null) return;

    final padding = _padding;
    // Never Duration.zero: the Android binding throws.
    final duration = Duration(milliseconds: opening ? 1 : 750);

    if (bounds.latitudeNorth == bounds.latitudeSouth &&
        bounds.longitudeEast == bounds.longitudeWest) {
      await controller.animateCamera(
        center: ml.Geographic(
          lat: bounds.latitudeNorth,
          lon: bounds.longitudeEast,
        ),
        zoom: _kPointZoom,
        nativeDuration: duration,
      );
    } else if (opening) {
      await fitBoundsReliably(controller, bounds: bounds, padding: padding);
    } else {
      await controller.fitBoundsKeepingRotation(
        bounds: bounds,
        padding: padding,
        nativeDuration: duration,
      );
    }
    if (mounted) _updateClusters();
  }

  void _onMapEvent(ml.MapEvent event) {
    if (event is ml.MapEventCameraIdle) {
      _updateClusters();
    } else if (event is ml.MapEventClick) {
      final controller = _controller;
      if (controller == null) return;
      final hits = controller.featuresAtPoint(
        event.screenPoint,
        layerIds: const ['clusters'],
      );
      if (hits.isNotEmpty) _openCircle(controller, hits.first.properties);
    }
  }

  /// Zooms in until the circle splits, or until its routes show.
  void _openCircle(ml.MapController controller, Map<String, Object?> tapped) {
    final data = widget.data;
    final clusterId = (tapped['cluster_id'] as num?)?.toInt();
    final trailId = tapped['id'];
    final circle = _circles.firstWhereOrNull((c) {
      final properties = c['properties'] as Map;
      return clusterId != null
          ? properties['cluster_id'] == clusterId
          : properties['id'] == trailId;
    });
    if (circle == null) return;

    // Not where the tap was: zooming in would multiply the distance.
    final [lon as double, lat as double] =
        (circle['geometry'] as Map)['coordinates'] as List;
    final position = ml.Geographic(lat: lat, lon: lon);

    if (clusterId != null) {
      final splitZoom = data.index.splitZoomOf(clusterId);
      if (splitZoom < _kRoutesZoom) {
        _zoomTo(controller, position, splitZoom.toDouble());
        return;
      }
    }

    final bounds = data.boundsOf(
      clusterId != null
          ? data.index.itemsOf(clusterId)
          : [
              for (final a in data.activities)
                if (a.trail?.id == trailId) a,
            ],
    );
    if (bounds != null && _fitsWithRoutes(controller, bounds)) {
      _fit(bounds);
    } else {
      _zoomTo(controller, position, _kRoutesZoom);
    }
  }

  /// Whether all of [bounds] can be in view while the map shows routes.
  bool _fitsWithRoutes(ml.MapController controller, ml.LngLatBounds bounds) {
    final size = Rect.fromPoints(
      controller.toScreenLocation(
        ml.Geographic(lat: bounds.latitudeNorth, lon: bounds.longitudeWest),
      ),
      controller.toScreenLocation(
        ml.Geographic(lat: bounds.latitudeSouth, lon: bounds.longitudeEast),
      ),
    ).size;
    final scale = math.pow(2, _kRoutesZoom - controller.getCamera().zoom);
    final area = _padding.deflateSize(context.size!);
    return size.width * scale < area.width && size.height * scale < area.height;
  }

  /// Puts [position] in the middle of the map above the sheet.
  void _zoomTo(
    ml.MapController controller,
    ml.Geographic position,
    double zoom,
  ) {
    // A little further, as the camera may stop just short of a whole level.
    final target = zoom + 0.1;
    final scale = math.pow(2, controller.getCamera().zoom - target).toDouble();
    // The middle of the whole map is that much lower. Not the padding of the
    // camera, which Android keeps for later moves.
    final offset = Offset(0, _coveredHeight / 2) * scale;
    controller.animateCamera(
      center: controller.toLngLat(
        controller.toScreenLocation(position) + offset,
      ),
      zoom: target,
      nativeDuration: const Duration(milliseconds: 750),
    );
  }

  /// How much of the map the sheet covers, unless it is pulled up for the list.
  double get _coveredHeight =>
      _height * math.min(_sheetSize.value, _mediumSize);

  EdgeInsets get _padding =>
      EdgeInsets.fromLTRB(32, 32, 32, _coveredHeight + 32);

  void _showMap(double minSize) {
    if (_sheetScrollController?.hasClients == true) {
      _sheetScrollController!.jumpTo(0);
    }
    _sheetController.animateTo(
      minSize,
      curve: Curves.easeOut,
      duration: const Duration(milliseconds: 300),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = _height = constraints.maxHeight;
        final bottomInset = MediaQuery.paddingOf(context).bottom;
        final minSize = math.min(
          (_minHeight + bottomInset) / height,
          _mediumSize,
        );
        return Stack(
          children: [
            // Offstage, not removed, while the sheet covers it: the map and
            // its camera stay alive.
            ValueListenableBuilder(
              valueListenable: _sheetSize,
              builder: (context, size, child) =>
                  Offstage(offstage: size >= 1, child: child),
              child: _buildMap(context, minSize * height),
            ),
            ValueListenableBuilder(
              valueListenable: _sheetSize,
              builder: (context, size, child) => Positioned(
                right: 16,
                bottom: height * math.min(size, _mediumSize) + 12,
                child: child!,
              ),
              child: _buildShowAllButton(context),
            ),
            _buildSheet(context, minSize),
            if (widget.showMapButton) _buildMapButton(context, minSize),
          ],
        );
      },
    );
  }

  Widget _buildMap(BuildContext context, double minSheetHeight) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final minZoom = _kRoutesZoom;
    return TrailCollectionMap(
      showSkeleton: true,
      onMapCreated: (controller) => _controller = controller,
      onStyleLoaded: _onStyleLoaded,
      onMapEvent: _onMapEvent,
      layers: [
        ...trailPolylineLayers(widget.data.trailLines, minZoom: minZoom),
        ml.PolylineLayer(
          polylines: widget.data.activityLines,
          color: isDark ? _kRepeatColorDark : _kRepeatColorLight,
          width: 5,
          minZoom: minZoom,
        ),
      ],
      children: [
        const WandererMapCompass(hideIfRotatedNorth: true),
        const WandererMapScalebar(alignment: Alignment.topLeft),
        WandererAttribution(
          alignment: Alignment.bottomLeft,
          padding: EdgeInsets.only(left: 10, bottom: minSheetHeight + 8),
        ),
      ],
    );
  }

  Widget _buildShowAllButton(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 4,
      shadowColor: Colors.black26,
      shape: const CircleBorder(),
      child: IconButton(
        icon: const FaIcon(FontAwesomeIcons.expand, size: 18),
        tooltip: AppLocalizations.of(context)!.statistics_show_all_routes,
        onPressed: () => _fit(widget.data.bounds),
      ),
    );
  }

  Widget _buildSheet(BuildContext context, double minSize) {
    final theme = Theme.of(context);
    return DraggableScrollableSheet(
      controller: _sheetController,
      initialChildSize: _mediumSize,
      minChildSize: minSize,
      maxChildSize: 1,
      snap: true,
      snapSizes: [if (minSize < _mediumSize) _mediumSize],
      builder: (context, scrollController) {
        _sheetScrollController = scrollController;
        return ValueListenableBuilder(
          valueListenable: _sheetSize,
          builder: (context, size, child) => Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: theme.canvasColor,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(size >= 1 ? 0 : 16),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.15),
                  blurRadius: 10,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: child,
          ),
          // For the ripples of the rows.
          child: Material(
            type: MaterialType.transparency,
            child: CustomScrollView(
              controller: scrollController,
              slivers: [
                SliverToBoxAdapter(
                  child: Center(
                    child: Container(
                      width: 30,
                      height: 5,
                      margin: const EdgeInsets.only(top: 12, bottom: 8),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.outline,
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ),
                ...widget.slivers,
              ],
            ),
          ),
        );
      },
    );
  }

  /// Brings the map back once the sheet covers it.
  Widget _buildMapButton(BuildContext context, double minSize) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: MediaQuery.paddingOf(context).bottom + 24,
      child: ValueListenableBuilder(
        valueListenable: _sheetSize,
        builder: (context, size, child) =>
            Visibility(visible: size >= 1, child: child!),
        child: Center(
          child: FilledButton.icon(
            onPressed: () => _showMap(minSize),
            icon: const FaIcon(FontAwesomeIcons.map),
            label: Text(AppLocalizations.of(context)!.map),
          ),
        ),
      ),
    );
  }
}
