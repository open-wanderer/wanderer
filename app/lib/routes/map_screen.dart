import 'package:wanderer/components/map/map_ui_controls.dart';

import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:gpx/gpx.dart' show Wpt;
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/async_loader.dart';
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/components/base/wanderer_attribution.dart';
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/components/map/center_on_location_button.dart';
import 'package:wanderer/components/map/location_marker_layer.dart';
import 'package:wanderer/components/map/trail_layer.dart'
    show trailPolylineLayers;
import 'package:wanderer/components/map/trail_markers.dart';
import 'package:wanderer/components/route_planner/travel_profile_sheet.dart';
import 'package:wanderer/components/trail/trail_card.dart';
import 'package:wanderer/components/trail/trail_list_item.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/global_search_models.dart';
import 'package:wanderer/models/route_travel_bucket.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_summary.dart';
import 'package:wanderer/provider/foreground_position_stream_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_camera_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/map_cluster_search_provider.dart';
import 'package:wanderer/provider/trail/map_library_provider.dart';
import 'package:wanderer/provider/trail/map_trail_search_provider.dart';
import 'package:wanderer/provider/trail/map_viewport_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_deletion_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart'
    show downloadedTrailIdsProvider;
import 'package:wanderer/provider/trail/trail_polyline_provider.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/gpx/conversion.dart' show haversineMeters;
import 'package:wanderer/util/map/reliable_fit_bounds.dart';
import 'package:wanderer/util/map/sheet_metrics.dart';
import 'package:wanderer/util/trail/route_location.dart';

/// Zoom used when centering on a specific point (GPS fix or saved home
/// location).
const double _kPointZoom = 13.0;

/// World-view zoom for the (0,0) fallback when no other location is known.
const double _kWorldZoom = 3.0;

const Map<String, dynamic> _kEmptyFeatureCollection = {
  'type': 'FeatureCollection',
  'features': <Object>[],
};

class MapScreen extends ConsumerStatefulWidget {
  final ml.Geographic? initialCenter;
  final double? initialZoom;

  /// The navigation that asked for [initialCenter]; a different object means
  /// a new request to fly there. Compared by identity, not by coordinates:
  /// picking the same place again after the camera moved away (own-location
  /// button, panning) must still fly, while a plain rebuild of the same
  /// route must not.
  final Object? focusRequest;

  const MapScreen({
    super.key,
    this.initialCenter,
    this.initialZoom,
    this.focusRequest,
  });

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen>
    with TickerProviderStateMixin {
  ml.MapController? _controller;
  bool _initialSearchDone = false;

  /// The tapped trail, taken from the library offline and from the server's
  /// results online.
  TrailSummary? _selectedTrail;
  List<ml.Geographic>? _selectedPolyline;

  /// A tapped empty spot on the map, marked with a pin and offered as a
  /// route planner starting point. Mutually exclusive with [_selectedTrail].
  ml.Geographic? _selectedLocation;

  bool get _hasSelection => _selectedTrail != null || _selectedLocation != null;

  /// True from the moment the connection returns until the first search
  /// issued after that has ended. The cluster search provider still holds the
  /// answer from before the drop and keeps it while loading, so without the
  /// flag that answer would show as if it were fresh. The search ends the wait
  /// however it ends (answer, error, rebuilt provider), never by what the
  /// provider's value happens to do.
  bool _serverClustersPending = false;

  /// The same for the server's trail list search; see
  /// [_serverClustersPending].
  bool _serverTrailsPending = false;

  /// A GPS fix resolved after first build, used to re-center the camera once
  /// available. Only takes effect when there is neither an explicit
  /// [MapScreen.initialCenter] nor a [mapCameraProvider] save to defer to.
  ml.Geographic? _resolvedGpsCenter;
  StreamSubscription<LocationMarkerPosition?>? _gpsSub;

  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  late final ValueNotifier<double> _sheetSize;

  /// True while the sheet is fully expanded and hides the map completely.
  /// The map is then kept mounted but [Offstage], which takes the `hc`
  /// platform view out of the frame: no overlay surfaces and no raster/
  /// platform-thread merge while the sheet's list scrolls.
  final ValueNotifier<bool> _mapCovered = ValueNotifier<bool>(false);

  late final AnimationController _mapButtonController;
  late final Animation<double> _mapButtonScale;
  late final AnimationController _searchAreaController;
  late final Animation<double> _searchAreaScale;
  ScrollController? _sheetScrollController;

  double sheetMinSize = 0.5;
  final sheetMediumsize = 0.5;
  final sheetMaxSize = 1.0;

  @override
  void initState() {
    super.initState();
    _sheetController.addListener(_onSheetSizeChanged);
    _sheetSize = ValueNotifier<double>(sheetMinSize);
    _mapButtonController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
      reverseDuration: const Duration(milliseconds: 0),
    );
    _mapButtonScale = CurvedAnimation(
      parent: _mapButtonController,
      curve: Curves.elasticOut,
      reverseCurve: Curves.easeOut,
    );
    _searchAreaController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
      reverseDuration: const Duration(milliseconds: 0),
    );
    _searchAreaScale = CurvedAnimation(
      parent: _searchAreaController,
      curve: Curves.elasticOut,
      reverseCurve: Curves.easeOut,
    );

    // Only chase a GPS fix when neither an explicit route target nor a
    // saved camera already decides the initial focus.
    if (widget.initialCenter == null && ref.read(mapCameraProvider) == null) {
      // Held open until the seed fix lands (or the screen goes away), then
      // released — see _cancelGpsSeed. Without the pairing the receiver
      // would keep running for the rest of the app session.
      ref.read(foregroundPositionStreamProvider.notifier).acquire();
      _gpsSub = ref.read(foregroundPositionStreamProvider).listen((position) {
        if (position == null || _resolvedGpsCenter != null) return;
        _cancelGpsSeed();
        final center = ml.Geographic(
          lat: position.latitude,
          lon: position.longitude,
        );
        setState(() => _resolvedGpsCenter = center);
        _controller
            ?.animateCamera(
              center: center,
              zoom: _kPointZoom,
              nativeDuration: const Duration(milliseconds: 750),
            )
            .then((_) {
              if (mounted) _searchVisibleArea();
            });
      }, onError: (_) {});
    }
  }

  @override
  void didUpdateWidget(MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newCenter = widget.initialCenter;
    if (newCenter != null &&
        !identical(widget.focusRequest, oldWidget.focusRequest)) {
      final controller = _controller;
      if (controller == null) return;
      controller
          .animateCamera(
            center: newCenter,
            zoom: widget.initialZoom ?? 13.0,
            nativeDuration: const Duration(milliseconds: 750),
          )
          .then((_) {
            if (mounted) _searchVisibleArea();
          });
    }
  }

  /// Records the area the map currently shows and, while online, searches
  /// trails and clusters there. Offline the library answers from the recorded
  /// area instead.
  void _searchVisibleArea() {
    final controller = _controller;
    if (controller == null) return;
    final bounds = controller.getVisibleRegion();
    final zoom = controller.getCamera().zoom;
    ref.read(mapViewportProvider.notifier).set(bounds, zoom);
    if (!ref.read(onlineStatusProvider)) return;
    final clusters = ref
        .read(
          mapClusterSearchProvider(authorId: null, filterId: 'map').notifier,
        )
        .searchInBounds(bounds, zoom);
    final trails = ref
        .read(mapTrailSearchProvider(authorId: null, filterId: 'map').notifier)
        .searchInBounds(bounds);
    // A search issued while the results from before the drop are hidden is
    // the one that brings the new ones. Without a map there is no area to
    // search, so the first search of the map takes over.
    if (_serverClustersPending) clusters.whenComplete(_endClustersWait);
    if (_serverTrailsPending) trails.whenComplete(_endTrailsWait);
  }

  void _endClustersWait() {
    if (!mounted || !_serverClustersPending) return;
    setState(() => _serverClustersPending = false);
    _pushClusterSource().ignore();
  }

  void _endTrailsWait() {
    if (!mounted || !_serverTrailsPending) return;
    setState(() => _serverTrailsPending = false);
  }

  /// What the native cluster source holds right now: the library's clusters
  /// offline, the server's answer online, and nothing while that answer is
  /// still on its way after a reconnect.
  String _clusterGeojson() {
    final Map<String, dynamic>? data = !ref.read(onlineStatusProvider)
        ? ref.read(mapLibraryViewProvider('map'))?.featureCollection
        : _serverClustersPending
        ? null
        : ref
              .read(mapClusterSearchProvider(authorId: null, filterId: 'map'))
              .value;
    return jsonEncode(data ?? _kEmptyFeatureCollection);
  }

  /// Writes [_clusterGeojson] into the live cluster source. A failure is
  /// logged, never thrown: the map must survive a bad answer.
  Future<void> _pushClusterSource() async {
    final style = _controller?.style;
    if (style == null) return;
    try {
      await updateClusterSource(style, _clusterGeojson());
    } catch (e) {
      debugPrint('map_screen: failed to update the cluster source — $e');
    }
  }

  void _onSheetSizeChanged() {
    _sheetSize.value = _sheetController.size;
    _mapCovered.value = _sheetController.size >= sheetMaxSize;
    if (_sheetController.size >= sheetMaxSize) {
      if (!_mapButtonController.isAnimating &&
          !_mapButtonController.isCompleted) {
        _mapButtonController.forward();
      }
    } else {
      if (_mapButtonController.value > 0) {
        _mapButtonController.reverse();
      }
    }
  }

  /// Cancels the one-shot seed subscription and releases the GPS receiver
  /// acquired alongside it. Idempotent, because both the first fix and
  /// [dispose] race to end the seed.
  void _cancelGpsSeed() {
    final sub = _gpsSub;
    if (sub == null) return;
    _gpsSub = null;
    sub.cancel();
    ref.read(foregroundPositionStreamProvider.notifier).release();
  }

  @override
  void dispose() {
    _cancelGpsSeed();
    _sheetController.removeListener(_onSheetSizeChanged);
    _sheetController.dispose();
    _sheetSize.dispose();
    _mapCovered.dispose();
    _mapButtonController.dispose();
    _searchAreaController.dispose();
    super.dispose();
  }

  /// Selects [trailId] at once, then fits the camera to its route line once
  /// that resolves.
  ///
  /// The trail's metadata comes from the active source only: the library in
  /// view offline, the server's results online. The id is untrusted input, so
  /// an id that source does not hold selects nothing. The line comes from the
  /// stored copy of a library trail first; a trail without a usable line stays
  /// selected, without one.
  void _selectTrail(String trailId) {
    final List<TrailSummary> trails = ref.read(onlineStatusProvider)
        ? ref
                  .read(mapTrailSearchProvider(authorId: null, filterId: 'map'))
                  .value ??
              const []
        : ref.read(mapLibraryViewProvider('map'))?.inView ?? const [];
    final selected = trails.firstWhereOrNull((t) => t.id == trailId);
    if (selected == null) return;
    setState(() {
      _selectedTrail = selected;
      _selectedPolyline = null;
      _selectedLocation = null;
    });

    ref
        .read(trailPolylineProvider(trailId).future)
        .then((polyline) {
          if (!mounted || _selectedTrail?.id != trailId) return;
          if (polyline != null) {
            _controller?.fitBoundsKeepingRotation(
              bounds: ml.LngLatBounds.fromPoints(polyline),
              padding: const EdgeInsets.fromLTRB(40, 56, 40, 248),
              nativeDuration: const Duration(milliseconds: 750),
            );
          }
          setState(() => _selectedPolyline = polyline);
        })
        // The selection stays, without a line.
        .ignore();
  }

  /// The result sheet's no-matches state — extracted from the sheet list so
  /// the list itself could become a `ListView.builder` (see the search-sheet
  /// AsyncLoader below).
  Widget _buildSheetEmptyState(BuildContext context) {
    return Padding(
      padding: EdgeInsetsGeometry.only(top: 64),
      child: Column(
        children: [
          SvgPicture.asset(
            "assets/svgs/empty_state_search_${Theme.of(context).brightness.name}.svg",
            semanticsLabel: 'wanderer comment empty state',
            height: 120,
          ),
          const SizedBox(height: 16),
          Text(
            AppLocalizations.of(context)!.no_trails_found,
            style: Theme.of(context).textTheme.labelLarge!.copyWith(
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }

  /// The trail list inside the draggable sheet, for the server's results
  /// online and the library's trails in view offline.
  ///
  /// MUST attach [scrollController] and stay scrollable in every state, empty
  /// included: the sheet drives its drag from the attached scroll position.
  /// Built with `.builder`, not children: the list can hold the whole library,
  /// and pre-constructing every row on each sheet rebuild would scale with it
  /// instead of with the visible slice. Index 0 is the header; the remainder
  /// is one row per trail, or the single empty state.
  Widget _buildSheetList(
    BuildContext context,
    List<TrailSummary> trails,
    ScrollController scrollController, {
    required bool offline,
    required double shellBottom,
  }) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;

    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 8, 16, shellBottom + 24),
      controller: scrollController,
      itemCount: 1 + (trails.isEmpty ? 1 : trails.length),
      itemBuilder: (context, index) {
        if (index > 0) {
          if (trails.isEmpty) return _buildSheetEmptyState(context);
          final t = trails[index - 1];
          return TrailCard(
            key: ValueKey(t.id),
            trail: t,
            onTrailSelect: () {
              final location = trailDetailLocation(t);
              if (location != null) context.push(location);
            },
          );
        }
        return ValueListenableBuilder<double>(
          valueListenable: _sheetSize,
          builder: (context, size, child) {
            final opacity = sheetHeaderOpacity(
              size,
              sheetMediumsize: sheetMediumsize,
            );
            final count = trails.length;

            return Column(
              children: [
                Opacity(
                  opacity: opacity,
                  child: Column(
                    children: [
                      Center(
                        child: Container(
                          width: 30,
                          height: 5,
                          margin: const EdgeInsets.only(top: 4),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.outline,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Center(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Opacity(
                                opacity: trails.isNotEmpty
                                    ? 1
                                    : (1 - size / sheetMediumsize).clamp(0, 1),
                                child: Text(
                                  "$count${!offline && count == 100 ? '+' : ''} ${l10n.trail(count)}",
                                  style: theme.textTheme.labelLarge,
                                ),
                              ),
                              if (offline) ...[
                                const SizedBox(width: 8),
                                Semantics(
                                  label: l10n.offline_title,
                                  child: FaIcon(
                                    FontAwesomeIcons.linkSlash,
                                    size: 12,
                                    color: theme.colorScheme.onSurface
                                        .withValues(alpha: 0.5),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: dynamicSheetPadding(
                    size,
                    sheetMinSize: sheetMinSize,
                    sheetMediumsize: sheetMediumsize,
                    sheetMaxSize: sheetMaxSize,
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final savedCamera = ref.read(mapCameraProvider);
    final isOnline = ref.watch(onlineStatusProvider);

    // Inside the shell's `extendBody` Scaffold this is the bottom app bar's
    // full height, system inset included — anchor bottom overlays to it, not
    // to kBottomNavigationBarHeight, or the docked FAB covers them on
    // 3-button-nav devices.
    final shellBottom = MediaQuery.paddingOf(context).bottom;

    sheetMinSize = (shellBottom + 80) / MediaQuery.of(context).size.height;

    // Initial-focus fallback chain, lowest priority first: (0,0) world view,
    // then the user's saved home location, then a resolved GPS fix. Each of
    // these only matters when there's neither an explicit route-provided
    // center nor a previously saved camera position (both handled below).
    ml.Geographic fallbackCenter = const ml.Geographic(lat: 0, lon: 0);
    double fallbackZoom = _kWorldZoom;
    final settingsLocation = ref.watch(settingsProvider)?.location;
    if (settingsLocation != null) {
      fallbackCenter = ml.Geographic(
        lat: settingsLocation.lat,
        lon: settingsLocation.lon,
      );
      fallbackZoom = _kPointZoom;
    }
    if (_resolvedGpsCenter != null) {
      fallbackCenter = _resolvedGpsCenter!;
      fallbackZoom = _kPointZoom;
    }

    // The camera is never touched by a connection change; only the results
    // behind the map and the sheet switch.
    ref.listen(onlineStatusProvider, (previous, online) {
      if (previous == false && online) {
        // The server results from before the drop stay out of sight until
        // the new answers arrive.
        setState(() {
          _serverClustersPending = true;
          _serverTrailsPending = true;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _pushClusterSource().ignore();
        });
        _searchVisibleArea();
      }
      if (previous == true && !online) {
        final selected = _selectedTrail;
        // A subscription rather than a read: the library is released as soon
        // as nothing listens, and the rebuild that follows reads the same
        // instance instead of loading the library a second time.
        final library = selected == null
            ? null
            : ref.listenManual(downloadedTrailIdsProvider, (_, _) {});
        setState(() {
          _serverClustersPending = false;
          _serverTrailsPending = false;
          // A trail that is not in the library cannot be opened offline.
          if (selected != null && !library!.read().contains(selected.id)) {
            _selectedTrail = null;
            _selectedPolyline = null;
          }
        });
        // After the build that first watches the library view, so the index
        // is built once for it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          library?.close();
          if (mounted) _pushClusterSource().ignore();
        });
      }
    });

    // Swap the native cluster source's data in place on every new
    // mapClusterSearchProvider result — never remove and re-add the source.
    // An answer that arrives after the connection dropped is ignored, so it
    // cannot replace the library's clusters.
    ref.listen(mapClusterSearchProvider(authorId: null, filterId: 'map'), (
      previous,
      next,
    ) {
      if (!ref.read(onlineStatusProvider)) return;
      if (next.value == null || next.isLoading) return;
      _pushClusterSource().ignore();
    });

    // `_selectedTrail` is local state, so the providers splicing the deleted
    // trail out of their results does not reach it — without this the user
    // pops back from the detail screen onto a selection panel (and a drawn
    // polyline) for a trail that no longer exists, whose "view" button
    // navigates straight into a 404.
    //
    // Keyed on the announced id rather than "selection vanished from
    // results": panning away from the selected trail also drops it from the
    // bounds search, and that must keep the selection intact.
    ref.listen(trailDeletionsProvider, (previous, next) {
      if (next == null || _selectedTrail?.id != next.id) return;
      setState(() {
        _selectedTrail = null;
        _selectedPolyline = null;
      });
    });

    final filterAsync = ref.watch(trailFilterProvider('map'));
    final activeFilterCount = filterAsync.hasValue
        ? _countActiveFilters(
            filterAsync.value!,
            ref.read(trailFilterProvider('map').notifier).defaultFilter,
            online: isOnline,
          )
        : 0;

    // Online, mapTrailSearchProvider powers the bottom-sheet TrailCard list
    // and the tapped-trail metadata lookup — the cluster endpoint's
    // attributesToRetrieve only includes id/_geo/bounding_box_diagonal.
    final searchResultAsync = ref.watch(
      mapTrailSearchProvider(authorId: null, filterId: 'map'),
    );
    final trails = searchResultAsync.value ?? [];
    final allCategories = ref.watch(categoryProvider).value ?? [];
    final allSubcategories = ref.watch(subcategoryProvider);

    // Online, mapClusterSearchProvider drives the native cluster circle/count
    // layers (cluster_layer.dart) AND the unclustered category-icon
    // WidgetLayer markers below.
    final clusterAsync = ref.watch(
      mapClusterSearchProvider(authorId: null, filterId: 'map'),
    );

    // Offline the library takes the place of both providers above. It is only
    // watched then, so the library stays out of memory while online.
    final libraryView = isOnline
        ? null
        : ref.watch(mapLibraryViewProvider('map'));
    if (!isOnline) {
      ref.listen(mapLibraryViewProvider('map'), (previous, next) {
        _pushClusterSource().ignore();
      });
      // The library view above already holds the library, so this adds no
      // second build. A trail that leaves the library while it is selected
      // can no longer be opened offline.
      ref.listen(downloadedTrailIdsProvider, (previous, ids) {
        final selected = _selectedTrail;
        if (selected == null || ids.contains(selected.id)) return;
        setState(() {
          _selectedTrail = null;
          _selectedPolyline = null;
        });
      });
    }

    final featureCollection = isOnline
        ? (_serverClustersPending ? null : clusterAsync.value)
        : libraryView?.featureCollection;
    final features =
        (featureCollection?['features'] as List<dynamic>?) ?? const [];
    final List<TrailSummary> markerTrails = isOnline
        ? (_serverTrailsPending ? const <TrailSummary>[] : trails)
        : libraryView?.inView ?? const <TrailSummary>[];

    final unclusteredMarkers = buildUnclusteredTrailMarkers(
      features: features,
      trails: markerTrails,
      categories: allCategories,
      subcategories: allSubcategories,
      context: context,
      onTrailTap: _selectTrail,
    );

    return Stack(
      children: [
        // Offstage, not removed: the native map and its camera stay alive,
        // so shrinking the sheet (including the Map button's instant
        // collapse) shows it again without a remount and style load.
        ValueListenableBuilder<bool>(
          valueListenable: _mapCovered,
          builder: (context, covered, child) =>
              Offstage(offstage: covered, child: child),
          child: TrailCollectionMap(
            initCenter:
                widget.initialCenter ?? savedCamera?.center ?? fallbackCenter,
            initZoom: widget.initialZoom ?? savedCamera?.zoom ?? fallbackZoom,
            reloadOnReconnect: true,
            onMapCreated: (controller) => _controller = controller,
            onStyleLoaded: (style) async {
              // Fail soft on a malformed/oversized cluster response — never
              // crash the map.
              try {
                await addClusterLayers(style, _clusterGeojson());
              } catch (e) {
                debugPrint('map_screen: failed to add cluster layers — $e');
              }

              // Initial-load search trigger — fires once per widget lifetime,
              // not on every theme-swap style reload.
              if (!_initialSearchDone) {
                _initialSearchDone = true;
                _searchVisibleArea();
              }
            },
            onMapEvent: (event) {
              if (event is ml.MapEventStartMoveCamera &&
                  event.reason == ml.CameraChangeReason.apiGesture) {
                _searchAreaController.forward();
                return;
              }

              if (event is ml.MapEventClick) {
                final controller = _controller;
                if (controller == null) return;

                // Only the native `clusters` circle layer needs
                // featuresAtPoint — unclustered points are WidgetLayer markers
                // that handle their own onTap directly.
                final clusterHits = controller.featuresAtPoint(
                  event.screenPoint,
                  layerIds: const ['clusters'],
                );
                if (clusterHits.isNotEmpty) {
                  // Offline this only records the new area, which the
                  // library's clusters and the sheet list are drawn from.
                  final currentZoom = controller.getCamera().zoom;
                  controller
                      .animateCamera(
                        center: event.point,
                        zoom: currentZoom + 2,
                        nativeDuration: const Duration(milliseconds: 400),
                      )
                      .then((_) {
                        if (mounted) _searchVisibleArea();
                      });
                  return;
                }

                // Background tap (not on a cluster or a marker widget). With
                // a trail selected it only deselects, so dismissing the trail
                // panel doesn't immediately open the location panel in its
                // place; otherwise it drops (or moves) the location marker.
                if (_selectedTrail != null) {
                  if (_sheetController.isAttached) {
                    _sheetController.animateTo(
                      sheetMediumsize,
                      curve: Curves.easeOut,
                      duration: const Duration(milliseconds: 300),
                    );
                  }
                  setState(() {
                    _selectedTrail = null;
                    _selectedPolyline = null;
                  });
                  return;
                }
                setState(() => _selectedLocation = event.point);
                return;
              }

              if (event is ml.MapEventCameraIdle) {
                ref.read(onlineStatusProvider.notifier).recheckAfterMapMoved();
                final controller = _controller;
                if (controller != null) {
                  final camera = controller.getCamera();
                  ref
                      .read(mapCameraProvider.notifier)
                      .save(camera.center, camera.zoom);
                  ref
                      .read(mapViewportProvider.notifier)
                      .set(controller.getVisibleRegion(), camera.zoom);
                }
              }
            },
            layers: _selectedPolyline != null
                ? trailPolylineLayers([
                    ml.Feature<ml.LineString>(
                      geometry: ml.LineString.from(_selectedPolyline!),
                    ),
                  ])
                : null,
            children: [
              if (unclusteredMarkers.isNotEmpty)
                ml.WidgetLayer(
                  allowInteraction: true,
                  markers: unclusteredMarkers,
                ),
              if (_selectedLocation != null)
                ml.WidgetLayer(
                  markers: [
                    ml.Marker(
                      point: _selectedLocation!,
                      size: const Size(32, 40),
                      // Pin tip, not its center, sits on the tapped point.
                      alignment: Alignment.bottomCenter,
                      child: FaIcon(
                        FontAwesomeIcons.locationDot,
                        size: 36,
                        color: Theme.of(context).brightness == Brightness.light
                            ? Theme.of(context).primaryColor
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
              const LocationMarkerLayer(),
              // Clears the search bar below the status bar.
              Positioned(
                top: MediaQuery.paddingOf(context).top + 76,
                right: 8,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: const [
                    WandererMapCompass(hideIfRotatedNorth: true),
                  ],
                ),
              ),
              const WandererMapScalebar(
                alignment: Alignment.topLeft,
                padding: EdgeInsets.only(left: 24, top: 112),
              ),
              WandererAttribution(
                alignment: Alignment.bottomLeft,
                padding: EdgeInsets.only(
                  left: 10,
                  bottom: kBottomNavigationBarHeight + 45,
                ),
              ),
            ],
          ),
        ),

        // Rides up with the sheet as it drags from min to medium size, then
        // holds still at that height and gets covered as the sheet expands
        // past medium. The center button needs only the GPS, so it stays
        // offline; the search-this-area button below it needs the instance.
        if (!_hasSelection)
          ValueListenableBuilder<double>(
            valueListenable: _sheetSize,
            builder: (context, sheetSize, child) {
              final clampedSize = sheetSize < sheetMediumsize
                  ? sheetSize
                  : sheetMediumsize;
              return Positioned(
                bottom: MediaQuery.of(context).size.height * clampedSize + 12,
                right: 16,
                child: child!,
              );
            },
            child: CenterOnLocationButton(
              onPressed: (center) => _controller?.animateCamera(
                center: center,
                zoom: _kPointZoom,
                nativeDuration: const Duration(milliseconds: 750),
              ),
            ),
          ),

        if (!_hasSelection && isOnline)
          ValueListenableBuilder(
            valueListenable: _sheetSize,
            builder: (context, sheetSize, child) {
              final clampedSize = sheetSize < sheetMediumsize
                  ? sheetSize
                  : sheetMediumsize;
              return Positioned(
                bottom: MediaQuery.of(context).size.height * clampedSize + 12,
                left: 0,
                right: 0,
                child: Center(
                  child: ScaleTransition(
                    scale: _searchAreaScale,
                    child: FilledButton.icon(
                      onPressed: () {
                        _searchAreaController.reverse();
                        _searchVisibleArea();
                      },
                      icon: const FaIcon(
                        FontAwesomeIcons.mapLocationDot,
                        size: 14,
                      ),
                      label: Text(
                        AppLocalizations.of(context)!.search_this_area,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),

        // Hidden, not removed, so it keeps its size across a selection — but
        // an invisible sheet still hit-tests, so map taps over it (anywhere
        // below its last snap height) would never reach the map.
        //
        // The key must sit on this outermost widget: the conditional buttons
        // above drop out of the Stack on selection, and an unkeyed child here
        // gets remounted, leaving two sheets on one controller (the old one's
        // dispose detaches it from the new one, which then crashes in
        // _onExtentReplaced on its next rebuild).
        IgnorePointer(
          key: const ValueKey('trail_sheet'),
          ignoring: _hasSelection,
          child: Opacity(
            opacity: _hasSelection ? 0 : 1,
            child: DraggableScrollableSheet(
              controller: _sheetController,
              initialChildSize: sheetMediumsize,
              minChildSize: sheetMinSize,
              maxChildSize: sheetMaxSize,
              snap: true,
              snapSizes: [sheetMinSize, sheetMediumsize, sheetMaxSize],
              builder: (context, scrollController) {
                _sheetScrollController = scrollController;
                return ValueListenableBuilder<double>(
                  valueListenable: _sheetSize,
                  builder: (context, size, child) => Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).canvasColor,
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(size >= sheetMaxSize ? 0 : 16),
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
                  // The list's source follows the connection alone, deliberately
                  // NOT `searchResultAsync.hasError`: `mapTrailSearchProvider`
                  // is keepAlive, so returning to this screen offline after an
                  // online visit replays the previous results with no error
                  // set, stale trails of an earlier search. Offline the list
                  // stays loading until the library view exists, so an unknown
                  // view never reads as an empty one.
                  child: AsyncLoader<List<TrailSummary>>(
                    asyncValue: isOnline
                        ? _serverTrailsPending
                              ? const AsyncLoading<List<TrailSummary>>()
                              : searchResultAsync.whenData<List<TrailSummary>>(
                                  (results) => results,
                                )
                        : libraryView == null
                        ? const AsyncValue<List<TrailSummary>>.loading()
                        : AsyncValue<List<TrailSummary>>.data(
                            libraryView.inView,
                          ),
                    mockData: List<TrailSummary>.generate(
                      5,
                      (_) => TrailSearchResult.mock(),
                    ),
                    builder: (trails) => _buildSheetList(
                      context,
                      trails,
                      scrollController,
                      offline: !isOnline,
                      shellBottom: shellBottom,
                    ),
                  ),
                );
              },
            ),
          ),
        ),

        SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0),

              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Searching needs the instance. Absorbing the tap, rather
                  // than only dropping the handler, keeps it from reaching
                  // the map and dropping a location pin behind the bar.
                  Semantics(
                    enabled: isOnline,
                    child: AbsorbPointer(
                      absorbing: !isOnline,
                      child: Opacity(
                        opacity: isOnline ? 1 : 0.38,
                        child: GestureDetector(
                          onTap: isOnline
                              ? () => context.push('/search')
                              : null,
                          child: Material(
                            color: Theme.of(context).colorScheme.surface,
                            elevation: 4,
                            shadowColor: Colors.black26,
                            borderRadius: BorderRadius.circular(30),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 13,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.search,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurface,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      AppLocalizations.of(context)!.search,
                                      style: const TextStyle(
                                        color: Colors.grey,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Stack(
                        clipBehavior: Clip.none,
                        children: [
                          ActionChip(
                            onPressed: () => context.push('/trail/filter'),
                            avatar: FaIcon(
                              FontAwesomeIcons.filter,
                              size: 14,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                            shape: StadiumBorder(
                              side: BorderSide(color: Colors.transparent),
                            ),
                            label: Text(AppLocalizations.of(context)!.filter),
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .surface,
                            elevation: 4,
                          ),
                          if (activeFilterCount > 0)
                            Positioned(
                              top: -2,
                              right: 3,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).primaryColor,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '$activeFilterCount',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      ActionChip(
                        onPressed: () => context.push('/trail/sort'),
                        avatar: FaIcon(
                          FontAwesomeIcons.arrowDownShortWide,
                          size: 14,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                        shape: StadiumBorder(
                          side: BorderSide(color: Colors.transparent),
                        ),
                        label: Text(AppLocalizations.of(context)!.sort),
                        backgroundColor: Theme.of(context).colorScheme.surface,
                        elevation: 4,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),

        Positioned(
          bottom: shellBottom + 40,
          left: 0,
          right: 0,
          child: Center(
            child: ScaleTransition(
              scale: _mapButtonScale,
              child: FilledButton.icon(
                onPressed: () {
                  if (_sheetScrollController?.hasClients == true) {
                    _sheetScrollController!.jumpTo(0);
                  }
                  _sheetController.animateTo(
                    sheetMinSize,
                    curve: Curves.easeOut,
                    duration: const Duration(milliseconds: 300),
                  );
                },
                icon: const FaIcon(FontAwesomeIcons.map),
                label: Text(AppLocalizations.of(context)!.map),
              ),
            ),
          ),
        ),

        if (_selectedTrail != null)
          Positioned(
            bottom: shellBottom + 37,
            left: 16,
            right: 16,
            child: Dismissible(
              key: ValueKey(_selectedTrail!.id),
              direction: DismissDirection.down,
              onDismissed: (_) {
                setState(() {
                  _selectedTrail = null;
                  _selectedPolyline = null;
                });
              },
              child: TrailListItem(
                trail: _selectedTrail!,
                onTrailSelect: () {
                  final trail = _selectedTrail;
                  final location = trail == null
                      ? null
                      : trailDetailLocation(trail);
                  if (location != null) context.push(location);
                },
              ),
            ),
          ),

        if (_selectedLocation != null)
          Positioned(
            bottom: shellBottom + 37,
            left: 16,
            right: 16,
            child: Dismissible(
              // Stable, not keyed on the point: re-tapping the map only moves
              // the pin, and a per-point key remounted the panel (flicker).
              key: const ValueKey('selected_location_panel'),
              direction: DismissDirection.down,
              onDismissed: (_) => setState(() => _selectedLocation = null),
              child: _buildSelectedLocationPanel(_selectedLocation!),
            ),
          ),
      ],
    );
  }

  /// Location counterpart of the selected-trail [TrailListItem], styled to
  /// match it.
  Widget _buildSelectedLocationPanel(ml.Geographic location) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final unit = ref.watch(unitProvider);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.withValues(alpha: 0.2), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.selected_location,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              IconButton(
                icon: const FaIcon(FontAwesomeIcons.xmark, size: 18),
                tooltip: l10n.close,
                onPressed: () => setState(() => _selectedLocation = null),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Omitted rather than showing a placeholder while there is
                // no fix (permission denied, GPS still searching).
                StreamBuilder<LocationMarkerPosition?>(
                  stream: ref.watch(liveLocationProvider),
                  builder: (context, snapshot) {
                    final position = snapshot.data;
                    if (position == null) return const SizedBox.shrink();
                    final meters = haversineMeters(
                      Wpt(lat: position.latitude, lon: position.longitude),
                      Wpt(lat: location.lat, lon: location.lon),
                    );
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        l10n.distance_from_your_location(
                          formatDistance(meters, unit: unit),
                        ),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                OutlinedButton.icon(
                  onPressed: () => _planRouteFrom(location),
                  icon: const FaIcon(FontAwesomeIcons.route, size: 14),
                  label: Text(l10n.plan_route_from_here),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Same entry flow as the trail source screen's planner option — pick a
  /// travel profile, then open the planner — but centered on [location]
  /// instead of the user's position, with [location] as the first anchor.
  Future<void> _planRouteFrom(ml.Geographic location) async {
    final bucket = await showTravelProfileSheet(context);
    if (!mounted || bucket == null) return;
    context.push(
      '/route-planner',
      extra: {
        'travelProfile': bucket.costing,
        'costingOptions': bucket.costingOptions,
        'lat': location.lat,
        'lon': location.lon,
        'anchorAtCenter': true,
      },
    );
  }

  /// How many filters narrow the map. Offline the terms that only the
  /// instance can apply are left out.
  int _countActiveFilters(
    TrailFilter current,
    TrailFilter defaultFilter, {
    required bool online,
  }) {
    int count = 0;
    if (current.category.isNotEmpty) count++;
    if (online && current.tags.isNotEmpty) count++;
    if (current.hasDifficultyFilter) count++;
    if (online && current.author != null) count++;
    if (online && current.public != defaultFilter.public) count++;
    if (online && current.private != defaultFilter.private) count++;
    if (online && current.shared != defaultFilter.shared) count++;
    if (online && current.liked != defaultFilter.liked) count++;
    if (current.distanceMin > 0) count++;
    if (current.distanceMax < current.distanceLimit) count++;
    if (current.elevationGainMin > 0) count++;
    if (current.elevationGainMax < current.elevationGainLimit) count++;
    if (current.elevationLossMin > 0) count++;
    if (current.elevationLossMax < current.elevationLossLimit) count++;
    if (current.startDate != null) count++;
    if (current.endDate != null) count++;
    return count;
  }
}
