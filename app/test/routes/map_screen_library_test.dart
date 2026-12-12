import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/components/map/map_marker_gestures.dart';
import 'package:wanderer/components/trail/trail_card.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/models/trail.dart';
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
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/routes/map_screen.dart';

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
  bool holdFilter = false,
  List<Trail>? library,
}) async {
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  final platform = FakeMapPlatform.install(renderChildren: true);
  final backend = MapBackend();
  backend.healthStatus = 503;
  if (holdClusterSearch) backend.holdClusterSearch = Completer<void>();
  if (holdFilter) backend.holdFilter = Completer<void>();
  final stub = MapStubLibrary(library ?? _library);
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      apiProvider.overrideWith(() => MapStubApi(backend)),
      authProvider.overrideWith(MapStubSignedInAuth.new),
      trailLibraryProvider.overrideWith(() => stub),
      mapStyleJsonProvider.overrideWith((ref) => testMapStyle),
      mapStyleSourcesProvider.overrideWith(MapStubSources.new),
      settingsProvider.overrideWithValue(null),
      categoryProvider.overrideWith(MapNoCategories.new),
      subcategoryProvider.overrideWithValue(const <Subcategory>[]),
      unitProvider.overrideWithValue('metric'),
      liveLocationProvider.overrideWith((ref) => const Stream.empty()),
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
}
