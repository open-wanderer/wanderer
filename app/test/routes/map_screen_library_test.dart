import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/map/center_on_location_button.dart';
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/components/map/location_marker_layer.dart';
import 'package:wanderer/components/map/map_marker_gestures.dart';
import 'package:wanderer/components/trail/trail_card.dart';
import 'package:wanderer/components/trail/trail_list_item.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/models/tag.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_summary.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/foreground_position_stream_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_deletion_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/provider/trail/trail_polyline_provider.dart';
import 'package:wanderer/routes/map_screen.dart';
import 'package:wanderer/util/geo/polyline.dart';

import '../components/map/fake_map_platform.dart';
import 'map_test_support.dart';

final _library = [
  libraryTrail('pair-a', lat: 47.0, lon: 11.0, name: 'Pair A'),
  libraryTrail('pair-b', lat: 47.0001, lon: 11.0001, name: 'Pair B'),
  libraryTrail('solo', lat: 46.5, lon: 10.5, name: 'Solo'),
  libraryTrail('', lat: 47.5, lon: 11.5, name: 'Unsynced capture'),
  libraryTrail('no-lat', name: 'No position'),
];

/// Three trails inside the fake map's first area and one far outside it, with
/// distinct creation dates so the default order (newest first) is fixed.
List<Trail> _sheetLibrary() => [
  libraryTrail('old', lat: 47.0, lon: 11.0, created: DateTime(2024, 1, 1)),
  libraryTrail('new', lat: 47.2, lon: 11.2, created: DateTime(2024, 1, 3)),
  libraryTrail('mid', lat: 46.8, lon: 10.8, created: DateTime(2024, 1, 2)),
  libraryTrail('far', lat: 30.0, lon: 40.0, created: DateTime(2024, 1, 4)),
];

const _farRegion = ml.LngLatBounds(
  longitudeWest: 39,
  longitudeEast: 41,
  latitudeSouth: 29,
  latitudeNorth: 31,
);

/// A pumped [MapScreen] on a fake native map that lays out its children.
class _MapTab {
  _MapTab(
    this.tester,
    this.container,
    this.backend,
    this.platform,
    this.stub,
    this.router,
  );

  final WidgetTester tester;
  final ProviderContainer container;
  final MapBackend backend;
  final FakeMapPlatform platform;
  final MapStubLibrary stub;
  final GoRouter router;

  FakeMapState get map => platform.map;

  AppLocalizations get l10n =>
      AppLocalizations.of(tester.element(find.byType(MapScreen)))!;

  String get location => router.state.uri.toString();

  /// The ids of the trail rows the sheet has built, top to bottom.
  List<String> get rowIds => tester
      .widgetList<TrailCard>(find.byType(TrailCard))
      .map((card) => card.trail.id)
      .toList();

  /// The trail shown on the selected card, or null when there is none.
  TrailSummary? get selected => tester
      .widgetList<TrailListItem>(find.byType(TrailListItem))
      .map((card) => card.trail)
      .firstOrNull;

  /// Whether the sheet is hidden behind a selection.
  bool get sheetHidden => tester
      .widget<IgnorePointer>(find.byKey(const ValueKey('trail_sheet')))
      .ignoring;

  /// How many single-trail requests the server received.
  int get trailFetches => backend.requests
      .where((p) => p.startsWith('/api/v1/trail/') && !p.endsWith('/filter'))
      .length;

  /// The route lines the map has been given to draw.
  List<ml.Layer> get lines => map.widget.layers;

  /// Taps the [index]th trail marker on the map.
  Future<void> tapMarker([int index = 0]) async {
    await tester.tapAt(
      tester.getCenter(find.byType(MapMarkerGestures).at(index)),
    );
    await settle();
  }

  /// Whether the result list in the sheet shows its loading skeleton.
  bool get sheetIsSkeleton => tester
      .widget<SkeletonizerScope>(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(SkeletonizerScope),
        ),
      )
      .enabled;

  /// Moves the visible area of the fake map and lets the map report that it
  /// stopped.
  Future<void> panTo(ml.LngLatBounds region, {double zoom = 9}) async {
    map.visibleRegion = region;
    map.cameraNow = ml.MapCamera(
      center: ml.Geographic(
        lat: (region.latitudeNorth + region.latitudeSouth) / 2,
        lon: (region.longitudeEast + region.longitudeWest) / 2,
      ),
      zoom: zoom,
      bearing: 30,
      pitch: 20,
    );
    map.emit(const ml.MapEventCameraIdle());
    await settle();
  }

  /// Lets the debounce of a started search pass and the search finish, and
  /// the sheet finish its switch from the skeleton to the rows.
  Future<void> settle() async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> goOffline() async {
    container.read(onlineStatusProvider.notifier).markOffline();
    await tester.pump();
  }

  Future<void> goOnline() async {
    container.read(onlineStatusProvider.notifier).markOnline();
    await tester.pump();
  }

  Map<String, dynamic> get lastClusterWrite {
    final write = map.fakeStyle.geoJsonUpdates.lastWhere(
      (u) => u.id == kClusterSourceId,
    );
    return jsonDecode(write.data) as Map<String, dynamic>;
  }

  List<Map<String, dynamic>> featuresOf(Map<String, dynamic> collection) =>
      (collection['features'] as List).cast<Map<String, dynamic>>();
}

Future<_MapTab> _open(
  WidgetTester tester, {
  bool online = true,
  bool holdClusterSearch = false,
  bool holdTrailSearch = false,
  bool holdFilter = false,
  List<Trail>? library,
  LocationMarkerPosition? position,
  List<Map<String, dynamic>> hits = const [],
  List<Map<String, dynamic>> features = const [],
  Map<String, String> storedLines = const {},
}) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  final platform = FakeMapPlatform.install(renderChildren: true);
  final backend = MapBackend();
  backend.healthStatus = 503;
  backend.trailHits = hits;
  backend.clusterFeatures = features;
  if (holdClusterSearch) backend.holdClusterSearch = Completer<void>();
  if (holdTrailSearch) backend.holdTrailSearch = Completer<void>();
  if (holdFilter) backend.holdFilter = Completer<void>();
  final stub = MapStubLibrary(library ?? _library);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      apiProvider.overrideWith(() => MapStubApi(backend)),
      authProvider.overrideWith(MapStubSignedInAuth.new),
      trailLibraryProvider.overrideWith(stub.create),
      storedTrailPolylineProvider.overrideWith((ref, id) => storedLines[id]),
      mapStyleJsonProvider.overrideWith((ref) => testMapStyle),
      mapStyleSourcesProvider.overrideWith(MapStubSources.new),
      settingsProvider.overrideWithValue(null),
      categoryProvider.overrideWith(MapNoCategories.new),
      subcategoryProvider.overrideWithValue(const <Subcategory>[]),
      unitProvider.overrideWithValue('metric'),
      liveLocationProvider.overrideWith(
        (ref) => Stream<LocationMarkerPosition?>.multi((controller) {
          if (position != null) controller.add(position);
        }),
      ),
    ],
  );
  addTearDown(container.dispose);
  if (!online) container.read(onlineStatusProvider.notifier).markOffline();

  Widget page(String text) => Scaffold(body: Text(text));
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const Scaffold(
          body: MapScreen(
            initialCenter: ml.Geographic(lat: 47, lon: 11),
            initialZoom: 9,
          ),
        ),
      ),
      GoRoute(path: '/search', builder: (_, _) => page('search')),
      GoRoute(path: '/trail/filter', builder: (_, _) => page('filter')),
      GoRoute(path: '/trail/sort', builder: (_, _) => page('sort')),
      GoRoute(
        path: '/trail/local/:localId',
        builder: (_, state) => page('local ${state.pathParameters['localId']}'),
      ),
      GoRoute(
        path: '/trail/:id',
        builder: (_, state) => page('trail ${state.pathParameters['id']}'),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    ),
  );
  final tab = _MapTab(tester, container, backend, platform, stub, router);
  await tab.settle();
  return tab;
}

void main() {
  testWidgets('offline from the start the library fills the cluster source '
      'and the markers', (tester) async {
    final tab = await _open(tester, online: false);

    final features = tab.featuresOf(tab.lastClusterWrite);
    final clusters = features.where(
      (f) => (f['properties'] as Map)['cluster'] == true,
    );
    final singles = features.where(
      (f) => (f['properties'] as Map)['cluster'] != true,
    );
    expect(clusters, hasLength(1));
    expect((clusters.single['properties'] as Map)['point_count'], 2);
    expect(
      (clusters.single['properties'] as Map)['point_count_abbreviated'],
      '2',
    );
    expect(singles, hasLength(1));
    expect((singles.single['properties'] as Map)['id'], 'solo');

    expect(find.byType(MapMarkerGestures), findsOneWidget);
    expect(tab.backend.searches, 0);
  });

  testWidgets('a drop swaps the server clusters for the library without a '
      'camera move or a reload', (tester) async {
    final tab = await _open(tester);
    expect(tab.backend.searches, 2);
    expect(tab.stub.builds, 0);
    expect(tab.featuresOf(tab.lastClusterWrite), isEmpty);
    final writes = tab.map.fakeStyle.geoJsonUpdates.length;

    await tab.goOffline();
    await tab.settle();

    expect(tab.map.fakeStyle.geoJsonUpdates.length, greaterThan(writes));
    final features = tab.featuresOf(tab.lastClusterWrite);
    expect(features, hasLength(2));
    expect(find.byType(MapMarkerGestures), findsOneWidget);
    expect(tab.map.cameraCalls, isEmpty);
    expect(tab.map.styles, isEmpty);
    expect(tab.backend.searches, 2);
  });

  testWidgets('a server answer that arrives after the drop does not replace '
      'the library clusters', (tester) async {
    final tab = await _open(tester, holdClusterSearch: true);

    await tab.goOffline();
    await tab.settle();
    final before = tab.lastClusterWrite;
    final writes = tab.map.fakeStyle.geoJsonUpdates.length;
    expect(tab.featuresOf(before), hasLength(2));

    tab.backend.holdClusterSearch!.complete();
    await tab.settle();

    expect(tab.lastClusterWrite, before);
    expect(tab.map.fakeStyle.geoJsonUpdates.length, writes);
  });

  testWidgets('a style reload while offline re-adds the library clusters', (
    tester,
  ) async {
    final tab = await _open(tester, online: false);
    final expected = tab.lastClusterWrite;

    tab.map.setStyle(testMapStyle);
    await tester.pump();
    await tab.settle();

    expect(tab.map.fakeStyle.sourceIds, [kClusterSourceId]);
    expect(
      jsonDecode(tab.map.fakeStyle.sourceData[kClusterSourceId]!),
      expected,
    );
  });

  group('offline sheet', () {
    testWidgets('lists the library trails in view, newest first, with the '
        'exact count and the offline icon', (tester) async {
      final tab = await _open(tester, online: false, library: _sheetLibrary());

      expect(find.text('3 ${tab.l10n.trail(3)}'), findsOneWidget);
      expect(find.textContaining('+'), findsNothing);
      expect(tab.rowIds, ['new', 'mid', 'old']);
      expect(offlineSheetIcon, findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == tab.l10n.offline_title,
        ),
        findsOneWidget,
      );
      expect(tester.widget<FaIcon>(offlineSheetIcon).size, 12);
      expect(find.text(tab.l10n.offline_title), findsNothing);
      expect(find.text(tab.l10n.offline_trail_search_body), findsNothing);
      expect(tab.backend.searches, 0);
    });

    testWidgets('shows the count of a large library without a plus', (
      tester,
    ) async {
      final many = [
        for (var i = 0; i < 120; i++)
          libraryTrail(
            't$i',
            lat: 47 + i * 0.001,
            lon: 11,
            created: DateTime(2024, 1, 1).add(Duration(minutes: i)),
          ),
      ];
      final tab = await _open(tester, online: false, library: many);

      expect(find.text('120 ${tab.l10n.trail(120)}'), findsOneWidget);
      expect(find.textContaining('+'), findsNothing);

      tab.stub.replace([many.first]);
      await tab.settle();
      expect(find.text('1 ${tab.l10n.trail(1)}'), findsOneWidget);
    });

    testWidgets('shows the empty state for an empty library', (tester) async {
      final tab = await _open(tester, online: false, library: const []);

      expect(find.text(tab.l10n.no_trails_found), findsOneWidget);
      expect(offlineSheetIcon, findsOneWidget);
      expect(tab.rowIds, isEmpty);
      expect(find.text(tab.l10n.offline_title), findsNothing);
      expect(find.text(tab.l10n.offline_trail_search_body), findsNothing);
      expect(tab.sheetIsSkeleton, isFalse);
    });

    testWidgets('shows the empty state when no trail is in view', (
      tester,
    ) async {
      final tab = await _open(tester, online: false, library: _sheetLibrary());
      expect(tab.rowIds, hasLength(3));

      await tab.panTo(
        const ml.LngLatBounds(
          longitudeWest: -81,
          longitudeEast: -79,
          latitudeSouth: -1,
          latitudeNorth: 1,
        ),
      );

      expect(find.text(tab.l10n.no_trails_found), findsOneWidget);
      expect(offlineSheetIcon, findsOneWidget);
      expect(tab.rowIds, isEmpty);
    });

    testWidgets('shows the empty state when the filter leaves nothing', (
      tester,
    ) async {
      final tab = await _open(tester, online: false, library: _sheetLibrary());

      tab.container
          .read(trailFilterProvider('map').notifier)
          .updateFilter((f) => f.copyWith(distanceMin: 1000));
      await tab.settle();

      expect(find.text(tab.l10n.no_trails_found), findsOneWidget);
      expect(offlineSheetIcon, findsOneWidget);
      expect(tab.rowIds, isEmpty);
    });

    testWidgets('shows the loading skeleton, not the empty state, until the '
        'library view exists', (tester) async {
      final tab = await _open(
        tester,
        online: false,
        library: _sheetLibrary(),
        holdFilter: true,
      );

      expect(tab.sheetIsSkeleton, isTrue);
      expect(find.text(tab.l10n.no_trails_found), findsNothing);

      tab.backend.holdFilter!.complete();
      await tab.settle();

      expect(tab.sheetIsSkeleton, isFalse);
      expect(tab.rowIds, ['new', 'mid', 'old']);
    });

    testWidgets('follows the camera without a server search', (tester) async {
      final tab = await _open(tester, online: false, library: _sheetLibrary());
      expect(tab.rowIds, ['new', 'mid', 'old']);
      final writes = tab.map.fakeStyle.geoJsonUpdates.length;

      await tab.panTo(_farRegion);

      expect(tab.rowIds, ['far']);
      expect(find.text('1 ${tab.l10n.trail(1)}'), findsOneWidget);
      expect(tab.map.fakeStyle.geoJsonUpdates.length, greaterThan(writes));
      final ids = tab
          .featuresOf(tab.lastClusterWrite)
          .map((f) => (f['properties'] as Map)['id']);
      expect(ids, ['far']);
      expect(tab.backend.searches, 0);
      expect(tab.backend.count(trailPath), 0);
    });

    testWidgets('a drop shows the library at once, without a camera event', (
      tester,
    ) async {
      final tab = await _open(tester, library: _sheetLibrary());
      expect(tab.backend.searches, 2);
      expect(offlineSheetIcon, findsNothing);

      await tab.goOffline();

      expect(tab.rowIds, ['new', 'mid', 'old']);
      expect(offlineSheetIcon, findsOneWidget);
      expect(tab.backend.searches, 2);
      expect(tab.map.cameraCalls, isEmpty);
    });

    testWidgets('online the header has no offline icon', (tester) async {
      final tab = await _open(tester);

      expect(offlineSheetIcon, findsNothing);
      expect(find.text('0 ${tab.l10n.trail(0)}'), findsOneWidget);
    });

    testWidgets('a cluster tap zooms in and refreshes the list for the new '
        'view without a server search', (tester) async {
      final tab = await _open(tester, online: false, library: _sheetLibrary());
      expect(tab.rowIds, ['new', 'mid', 'old']);

      tab.map.clusterHits = const [
        ml.RenderedFeature(id: 1, properties: {'cluster': true}),
      ];
      tab.map.visibleRegion = _farRegion;
      tab.map.cameraNow = const ml.MapCamera(
        center: ml.Geographic(lat: 30, lon: 40),
        zoom: 11,
        bearing: 30,
        pitch: 20,
      );
      tab.map.emit(
        const ml.MapEventClick(
          point: ml.Geographic(lat: 30, lon: 40),
          screenPoint: Offset(100, 100),
        ),
      );
      await tab.settle();

      expect(tab.map.cameraCalls, ['animateCamera']);
      expect(tab.backend.searches, 0);
      expect(tab.rowIds, ['far']);
      final ids = tab
          .featuresOf(tab.lastClusterWrite)
          .map((f) => (f['properties'] as Map)['id']);
      expect(ids, ['far']);
    });

    testWidgets('a tap on a row opens the trail', (tester) async {
      final tab = await _open(tester, online: false, library: _sheetLibrary());

      await tester.tap(find.byKey(const ValueKey('mid')));
      await tester.pump(const Duration(seconds: 1));

      expect(tab.location, '/trail/mid');
    });

    testWidgets('a tap on a row without an address does nothing', (
      tester,
    ) async {
      final draft = libraryTrail(
        'draft-id',
        lat: 47.0,
        lon: 11.0,
      ).copyWith(syncState: TrailSyncState.draft);
      final tab = await _open(tester, online: false, library: [draft]);
      expect(tab.rowIds, ['draft-id']);

      await tester.tap(find.byKey(const ValueKey('draft-id')));
      await tester.pump(const Duration(seconds: 1));

      expect(tab.location, '/');
    });
  });

  group('offline controls', () {
    const fix = LocationMarkerPosition(
      latitude: 47.1,
      longitude: 11.1,
      accuracy: 5,
    );

    Finder searchBar(_MapTab tab) => find.text(tab.l10n.search);

    Finder aboveSearchBar(_MapTab tab, bool Function(Widget) test) => find
        .ancestor(of: searchBar(tab), matching: find.byWidgetPredicate(test));

    Future<void> setFilter(
      _MapTab tab,
      TrailFilter Function(TrailFilter) update,
    ) async {
      tab.container
          .read(trailFilterProvider('map').notifier)
          .updateFilter(update);
      await tab.settle();
    }

    TrailFilter Function(TrailFilter) tagAndLiked({bool category = false}) =>
        (f) => f.copyWith(
          category: category ? const [Category(id: 'c', name: 'Hiking')] : [],
          tags: const [Tag(name: 'alpine')],
          liked: true,
        );

    testWidgets('offline the search bar absorbs taps and is dimmed', (
      tester,
    ) async {
      final tab = await _open(tester, online: false);

      expect(
        aboveSearchBar(tab, (w) => w is AbsorbPointer && w.absorbing),
        findsOneWidget,
      );
      expect(
        aboveSearchBar(tab, (w) => w is Opacity && w.opacity == 0.38),
        findsOneWidget,
      );
      expect(
        aboveSearchBar(
          tab,
          (w) => w is Semantics && w.properties.enabled == false,
        ),
        findsOneWidget,
      );
      await tester.tap(searchBar(tab));
      await tester.pump(const Duration(seconds: 1));

      expect(tab.location, '/');
      expect(
        find.byWidgetPredicate(
          (w) => w is FaIcon && w.icon == FontAwesomeIcons.locationDot.data,
        ),
        findsNothing,
      );
      expect(find.text(tab.l10n.selected_location), findsNothing);
    });

    testWidgets('online the search bar opens the search', (tester) async {
      final tab = await _open(tester);

      expect(
        aboveSearchBar(tab, (w) => w is AbsorbPointer && w.absorbing),
        findsNothing,
      );
      expect(
        aboveSearchBar(tab, (w) => w is Opacity && w.opacity < 1),
        findsNothing,
      );

      await tester.tap(searchBar(tab));
      await tester.pump(const Duration(seconds: 1));

      expect(tab.location, '/search');
    });

    testWidgets('a drop dims the search bar in place and a return restores '
        'it', (tester) async {
      final tab = await _open(tester);
      final before = tester.getRect(searchBar(tab));

      await tab.goOffline();
      expect(tester.getRect(searchBar(tab)), before);
      expect(
        aboveSearchBar(tab, (w) => w is AbsorbPointer && w.absorbing),
        findsOneWidget,
      );

      tab.container.read(onlineStatusProvider.notifier).markOnline();
      await tab.settle();
      expect(
        aboveSearchBar(tab, (w) => w is AbsorbPointer && w.absorbing),
        findsNothing,
      );
    });

    testWidgets('the badge counts three filters online and only the one that '
        'works on the device offline', (tester) async {
      final tab = await _open(tester);
      await setFilter(tab, tagAndLiked(category: true));
      expect(find.text('3'), findsOneWidget);

      await tab.goOffline();
      expect(find.text('3'), findsNothing);
      expect(find.text('1'), findsOneWidget);

      tab.container.read(onlineStatusProvider.notifier).markOnline();
      await tab.settle();
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('the badge is hidden offline when only server filters are '
        'set', (tester) async {
      final tab = await _open(tester);
      await setFilter(tab, tagAndLiked());
      expect(find.text('2'), findsOneWidget);

      await tab.goOffline();
      expect(find.text('2'), findsNothing);
      expect(find.text('1'), findsNothing);
      expect(find.text('0'), findsNothing);

      tab.container.read(onlineStatusProvider.notifier).markOnline();
      await tab.settle();
      expect(find.text('2'), findsOneWidget);
    });

    testWidgets('offline the center button shows and centers on the fix, and '
        'search this area is absent', (tester) async {
      final tab = await _open(tester, online: false, position: fix);

      expect(find.byType(CenterOnLocationButton), findsOneWidget);
      expect(find.byType(LocationMarkerLayer), findsOneWidget);
      expect(find.text(tab.l10n.search_this_area), findsNothing);

      await tester.tap(find.byType(CenterOnLocationButton));
      await tester.pump(const Duration(seconds: 1));

      expect(tab.map.cameraCalls, ['animateCamera']);
    });

    testWidgets('offline without a fix the center button is shown and does '
        'nothing', (tester) async {
      final tab = await _open(tester, online: false);

      expect(find.byType(CenterOnLocationButton), findsOneWidget);
      final button = tester.widget<IconButton>(
        find.descendant(
          of: find.byType(CenterOnLocationButton),
          matching: find.byType(IconButton),
        ),
      );
      expect(button.onPressed, isNull);
      expect(find.byType(SnackBar), findsNothing);
      expect(tab.map.cameraCalls, isEmpty);
    });

    testWidgets('offline the center button is hidden while a location is '
        'selected', (tester) async {
      final tab = await _open(tester, online: false, position: fix);
      expect(find.byType(CenterOnLocationButton), findsOneWidget);

      tab.map.emit(
        const ml.MapEventClick(
          point: ml.Geographic(lat: 47, lon: 11),
          screenPoint: Offset(100, 100),
        ),
      );
      await tab.settle();

      expect(find.text(tab.l10n.selected_location), findsOneWidget);
      expect(find.byType(CenterOnLocationButton), findsNothing);
    });

    testWidgets('online the center button and search this area are both '
        'present', (tester) async {
      final tab = await _open(tester, position: fix);

      expect(find.byType(CenterOnLocationButton), findsOneWidget);
      expect(find.text(tab.l10n.search_this_area), findsOneWidget);
      expect(find.byType(LocationMarkerLayer), findsOneWidget);
    });

    testWidgets('the filter and sort chips stay enabled offline', (
      tester,
    ) async {
      final tab = await _open(tester, online: false);

      for (final label in [tab.l10n.filter, tab.l10n.sort]) {
        final chip = tester.widget<ActionChip>(
          find.widgetWithText(ActionChip, label),
        );
        expect(chip.onPressed, isNotNull, reason: label);
      }
    });
  });

  group('selection', () {
    final line = PolylineUtil.encode(const [
      ml.Geographic(lat: 47.6, lon: 10.8),
      ml.Geographic(lat: 47.7, lon: 10.9),
    ]);

    List<Trail> oneTrail([String id = 'lib-a']) => [
      libraryTrail(id, lat: 47.6, lon: 10.8, name: 'Lib $id'),
    ];

    testWidgets('offline a tap on a marker shows the card of the library '
        'trail, hides the sheet and draws the stored line', (tester) async {
      final tab = await _open(
        tester,
        online: false,
        library: oneTrail(),
        storedLines: {'lib-a': line},
      );
      expect(tab.selected, isNull);
      expect(tab.sheetHidden, isFalse);

      await tab.tapMarker();

      expect(tab.selected?.id, 'lib-a');
      expect(tab.sheetHidden, isTrue);
      expect(tab.map.cameraCalls, ['fitBounds']);
      expect(tab.lines, isNotEmpty);
      expect(tab.trailFetches, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('offline a trail without a stored line shows its card, draws '
        'no line and leaves the camera alone', (tester) async {
      final tab = await _open(tester, online: false, library: oneTrail());

      await tab.tapMarker();

      expect(tab.selected?.id, 'lib-a');
      expect(tab.map.cameraCalls, isEmpty);
      expect(tab.lines, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(tab.trailFetches, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('offline a stored line that does not decode behaves like no '
        'line', (tester) async {
      final tab = await _open(
        tester,
        online: false,
        library: oneTrail(),
        storedLines: {'lib-a': 'x'},
      );

      await tab.tapMarker();

      expect(tab.selected?.id, 'lib-a');
      expect(tab.map.cameraCalls, isEmpty);
      expect(tab.lines, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tap on the card of a synced trail opens its detail', (
      tester,
    ) async {
      final tab = await _open(tester, online: false, library: oneTrail());
      await tab.tapMarker();

      await tester.tap(find.byType(TrailListItem));
      await tester.pump(const Duration(seconds: 1));

      expect(tab.location, '/trail/lib-a');
    });

    testWidgets('a tap on the card of a partly uploaded trail opens it by its '
        'local id', (tester) async {
      final pending = libraryTrail(
        'lib-a',
        lat: 47.6,
        lon: 10.8,
      ).copyWith(syncState: TrailSyncState.pending, localId: 'L1');
      final tab = await _open(tester, online: false, library: [pending]);
      await tab.tapMarker();
      expect(tab.selected?.id, 'lib-a');

      await tester.tap(find.byType(TrailListItem));
      await tester.pump(const Duration(seconds: 1));

      expect(tab.location, '/trail/local/L1');
    });

    testWidgets('a tap on the card of a trail without an address opens '
        'nothing', (tester) async {
      final pending = libraryTrail(
        'lib-a',
        lat: 47.6,
        lon: 10.8,
      ).copyWith(syncState: TrailSyncState.pending);
      final tab = await _open(tester, online: false, library: [pending]);
      await tab.tapMarker();
      expect(tab.selected?.id, 'lib-a');

      await tester.tap(find.byType(TrailListItem));
      await tester.pump(const Duration(seconds: 1));

      expect(tab.location, '/');
    });

    testWidgets('online a tap on a server marker shows that trail, and its '
        'stored line is drawn without a request for the trail', (tester) async {
      final tab = await _open(
        tester,
        hits: [trailHit('srv-1', name: 'Server one', lat: 47.6, lon: 10.8)],
        features: [clusterPoint('srv-1', lat: 47.6, lon: 10.8)],
        storedLines: {'srv-1': line},
      );
      expect(find.byType(MapMarkerGestures), findsOneWidget);

      await tab.tapMarker();

      expect(tab.selected?.id, 'srv-1');
      expect(tab.selected?.name, 'Server one');
      expect(tab.sheetHidden, isTrue);
      expect(tab.map.cameraCalls, ['fitBounds']);
      expect(tab.lines, isNotEmpty);
      expect(tab.trailFetches, 0);
    });

    testWidgets('a deletion announced for the selected library trail clears '
        'the card and the line', (tester) async {
      final tab = await _open(
        tester,
        online: false,
        library: oneTrail(),
        storedLines: {'lib-a': line},
      );
      await tab.tapMarker();
      expect(tab.selected?.id, 'lib-a');
      expect(tab.lines, isNotEmpty);

      tab.container.read(trailDeletionsProvider.notifier).announce('lib-a');
      await tab.settle();

      expect(tab.selected, isNull);
      expect(tab.lines, isEmpty);
      expect(tab.sheetHidden, isFalse);
    });

    testWidgets('a deletion announced for another trail keeps the selection', (
      tester,
    ) async {
      final tab = await _open(tester, online: false, library: oneTrail());
      await tab.tapMarker();

      tab.container.read(trailDeletionsProvider.notifier).announce('other');
      await tab.settle();

      expect(tab.selected?.id, 'lib-a');
    });

    testWidgets('a deletion announced for the selected server trail clears '
        'the card', (tester) async {
      final tab = await _open(
        tester,
        hits: [trailHit('srv-1', lat: 47.6, lon: 10.8)],
        features: [clusterPoint('srv-1', lat: 47.6, lon: 10.8)],
      );
      await tab.tapMarker();
      expect(tab.selected?.id, 'srv-1');

      tab.container.read(trailDeletionsProvider.notifier).announce('srv-1');
      await tab.settle();

      expect(tab.selected, isNull);
    });
  });

  group('connection changes', () {
    final line = PolylineUtil.encode(const [
      ml.Geographic(lat: 47.6, lon: 10.8),
      ml.Geographic(lat: 47.7, lon: 10.9),
    ]);

    final serverHits = [
      trailHit('srv-1', name: 'Server one', lat: 47.2, lon: 11.4),
      trailHit('srv-2', name: 'Server two', lat: 47.4, lon: 10.6),
    ];
    final serverFeatures = [
      clusterPoint('srv-1', lat: 47.2, lon: 11.4),
      clusterPoint('srv-2', lat: 47.4, lon: 10.6),
    ];
    final libraryNames = ['Trail new', 'Trail mid', 'Trail old'];

    List<Trail> oneTrail() => [
      libraryTrail('lib-a', lat: 47.6, lon: 10.8, name: 'Lib a'),
    ];

    Future<_MapTab> openOnline(
      WidgetTester tester, {
      List<Trail>? library,
      Map<String, String> storedLines = const {},
      List<Map<String, dynamic>>? hits,
      List<Map<String, dynamic>>? features,
    }) => _open(
      tester,
      library: library ?? _sheetLibrary(),
      hits: hits ?? serverHits,
      features: features ?? serverFeatures,
      storedLines: storedLines,
    );

    void expectNoServerRowsNorLibraryRows(_MapTab tab) {
      expect(tab.sheetIsSkeleton, isTrue);
      expect(tab.rowIds, isNotEmpty);
      expect(tab.rowIds, everyElement('mock-trail-id'));
      expect(find.text('Server one'), findsNothing);
      expect(find.text('Server two'), findsNothing);
      for (final name in libraryNames) {
        expect(find.text(name), findsNothing, reason: name);
      }
    }

    testWidgets('a return shows the skeleton with mock rows and an empty '
        'cluster source until the server answers', (tester) async {
      final tab = await openOnline(tester);
      expect(tab.rowIds, ['srv-1', 'srv-2']);
      expect(tab.featuresOf(tab.lastClusterWrite), hasLength(2));
      await tab.goOffline();
      await tab.settle();
      expect(tab.rowIds, ['new', 'mid', 'old']);

      tab.backend.holdTrailSearch = Completer<void>();
      tab.backend.holdClusterSearch = Completer<void>();
      await tab.goOnline();
      await tab.settle();

      expectNoServerRowsNorLibraryRows(tab);
      expect(tab.featuresOf(tab.lastClusterWrite), isEmpty);
      expect(find.byType(MapMarkerGestures), findsNothing);
      expect(tab.map.cameraCalls, isEmpty);

      tab.backend.holdTrailSearch!.complete();
      tab.backend.holdClusterSearch!.complete();
      await tab.settle();

      expect(tab.sheetIsSkeleton, isFalse);
      expect(tab.rowIds, ['srv-1', 'srv-2']);
      expect(tab.featuresOf(tab.lastClusterWrite), hasLength(2));
      expect(find.byType(MapMarkerGestures), findsNWidgets(2));
      expect(tab.map.cameraCalls, isEmpty);
    });

    testWidgets('with the cluster search held the server rows show and the '
        'cluster source and markers wait', (tester) async {
      final tab = await openOnline(tester);
      await tab.goOffline();
      await tab.settle();

      tab.backend.holdClusterSearch = Completer<void>();
      await tab.goOnline();
      await tab.settle();

      expect(tab.sheetIsSkeleton, isFalse);
      expect(tab.rowIds, ['srv-1', 'srv-2']);
      expect(tab.featuresOf(tab.lastClusterWrite), isEmpty);
      expect(find.byType(MapMarkerGestures), findsNothing);

      tab.backend.holdClusterSearch!.complete();
      await tab.settle();

      expect(tab.featuresOf(tab.lastClusterWrite), hasLength(2));
      expect(find.byType(MapMarkerGestures), findsNWidgets(2));
      expect(tab.map.cameraCalls, isEmpty);
    });

    testWidgets('with the trail search held the skeleton shows and the '
        'markers wait for the rows', (tester) async {
      final tab = await openOnline(tester);
      await tab.goOffline();
      await tab.settle();

      tab.backend.holdTrailSearch = Completer<void>();
      await tab.goOnline();
      await tab.settle();

      expectNoServerRowsNorLibraryRows(tab);
      expect(tab.featuresOf(tab.lastClusterWrite), hasLength(2));
      expect(find.byType(MapMarkerGestures), findsNothing);

      tab.backend.holdTrailSearch!.complete();
      await tab.settle();

      expect(tab.sheetIsSkeleton, isFalse);
      expect(tab.rowIds, ['srv-1', 'srv-2']);
      expect(find.byType(MapMarkerGestures), findsNWidgets(2));
      expect(tab.map.cameraCalls, isEmpty);
    });

    testWidgets('the style reload after a return re-adds the cluster source '
        'empty while the search is pending', (tester) async {
      final tab = await openOnline(tester);
      await tab.goOffline();
      await tab.settle();
      expect(tab.map.styles, isEmpty);

      tab.backend.holdClusterSearch = Completer<void>();
      await tab.goOnline();
      await tab.settle();

      expect(tab.map.styles, hasLength(1));
      expect(tab.map.fakeStyle.sourceIds, [kClusterSourceId]);
      final data = jsonDecode(
        tab.map.fakeStyle.sourceData[kClusterSourceId]!,
      ) as Map<String, dynamic>;
      expect(tab.featuresOf(data), isEmpty);
      expect(tab.map.cameraCalls, isEmpty);
    });

    testWidgets('a library trail selected offline keeps its card and line '
        'through a return and the answers', (tester) async {
      final tab = await _open(
        tester,
        online: false,
        library: oneTrail(),
        storedLines: {'lib-a': line},
      );
      await tab.tapMarker();
      expect(tab.selected?.id, 'lib-a');
      final calls = List.of(tab.map.cameraCalls);
      expect(calls, ['fitBounds']);

      tab.backend.holdTrailSearch = Completer<void>();
      tab.backend.holdClusterSearch = Completer<void>();
      await tab.goOnline();
      await tab.settle();

      expect(tab.selected?.id, 'lib-a');
      expect(tab.lines, isNotEmpty);
      expect(tab.sheetHidden, isTrue);
      expect(tab.map.cameraCalls, calls);

      tab.backend.holdTrailSearch!.complete();
      tab.backend.holdClusterSearch!.complete();
      await tab.settle();

      expect(tab.selected?.id, 'lib-a');
      expect(tab.lines, isNotEmpty);
      expect(tab.map.cameraCalls, calls);
    });

    testWidgets('a drop closes a selected server trail that is not in the '
        'library at once and leaves the sheet and the camera alone', (
      tester,
    ) async {
      final tab = await openOnline(
        tester,
        hits: [trailHit('srv-1', lat: 47.6, lon: 10.8)],
        features: [clusterPoint('srv-1', lat: 47.6, lon: 10.8)],
        storedLines: {'srv-1': line},
      );
      final list = find.descendant(
        of: find.byType(DraggableScrollableSheet),
        matching: find.byType(ListView),
      );
      final sheetTop = tester.getTopLeft(list).dy;
      await tab.tapMarker();
      expect(tab.selected?.id, 'srv-1');
      expect(tab.lines, isNotEmpty);
      final calls = List.of(tab.map.cameraCalls);

      tab.container.read(onlineStatusProvider.notifier).markOffline();
      await tester.pump();

      expect(tab.selected, isNull);
      expect(tab.lines, isEmpty);
      expect(tab.sheetHidden, isFalse);
      expect(tester.getTopLeft(list).dy, sheetTop);
      expect(tab.map.cameraCalls, calls);
    });

    testWidgets('a drop keeps a selected server trail that is in the '
        'library, with its card and line', (tester) async {
      final tab = await openOnline(
        tester,
        library: oneTrail(),
        hits: [trailHit('lib-a', lat: 47.6, lon: 10.8)],
        features: [clusterPoint('lib-a', lat: 47.6, lon: 10.8)],
        storedLines: {'lib-a': line},
      );
      await tab.tapMarker();
      expect(tab.selected?.id, 'lib-a');
      final calls = List.of(tab.map.cameraCalls);

      await tab.goOffline();
      await tab.settle();

      expect(tab.selected?.id, 'lib-a');
      expect(tab.lines, isNotEmpty);
      expect(tab.sheetHidden, isTrue);
      expect(tab.map.cameraCalls, calls);
    });

    testWidgets('a drop, a return and a drop in quick succession end offline '
        'with the library and the selection, and no camera call', (
      tester,
    ) async {
      final tab = await openOnline(
        tester,
        library: oneTrail(),
        hits: [trailHit('lib-a', lat: 47.6, lon: 10.8)],
        features: [clusterPoint('lib-a', lat: 47.6, lon: 10.8)],
      );
      await tab.tapMarker();
      expect(tab.selected?.id, 'lib-a');
      final searches = tab.backend.searches;

      tab.container.read(onlineStatusProvider.notifier).markOffline();
      await tester.pump();
      tab.container.read(onlineStatusProvider.notifier).markOnline();
      await tester.pump();
      tab.container.read(onlineStatusProvider.notifier).markOffline();
      await tab.settle();

      expect(offlineSheetIcon, findsOneWidget);
      expect(tab.selected?.id, 'lib-a');
      expect(tab.rowIds, ['lib-a']);
      final ids = tab
          .featuresOf(tab.lastClusterWrite)
          .map((f) => (f['properties'] as Map)['id']);
      expect(ids, ['lib-a']);
      expect(find.byType(MapMarkerGestures), findsOneWidget);
      expect(tab.map.cameraCalls, isEmpty);
      expect(tab.backend.searches, searches);
    });

    testWidgets('a server trail search that answers after a drop does not '
        'replace the library list', (tester) async {
      final tab = await _open(
        tester,
        library: _sheetLibrary(),
        hits: serverHits,
        features: serverFeatures,
        holdTrailSearch: true,
      );

      await tab.goOffline();
      await tab.settle();
      expect(tab.rowIds, ['new', 'mid', 'old']);

      tab.backend.holdTrailSearch!.complete();
      await tab.settle();

      expect(tab.rowIds, ['new', 'mid', 'old']);
      expect(offlineSheetIcon, findsOneWidget);
      expect(find.text('Server one'), findsNothing);
      expect(tab.map.cameraCalls, isEmpty);
    });
  });
}
