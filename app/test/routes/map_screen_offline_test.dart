import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/foreground_position_stream_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/map_style_json_provider.dart';
import 'package:wanderer/provider/map_style_sources_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/settings_provider.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/map_cluster_search_provider.dart';
import 'package:wanderer/provider/trail/map_trail_search_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/provider/trail/trail_filter_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/routes/map_screen.dart';

import '../components/map/fake_map_platform.dart';
import 'map_test_support.dart';

/// A pumped [MapScreen] on a fake native map.
class _MapTab {
  _MapTab(this.tester, this.container, this.backend, this.platform);

  final WidgetTester tester;
  final ProviderContainer container;
  final MapBackend backend;
  final FakeMapPlatform platform;

  FakeMapState get map => platform.map;

  AppLocalizations get l10n =>
      AppLocalizations.of(tester.element(find.byType(MapScreen)))!;

  /// Whether the result list in the sheet shows its loading skeleton.
  bool get sheetIsSkeleton => tester
      .widget<SkeletonizerScope>(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(SkeletonizerScope),
        ),
      )
      .enabled;

  /// Lets the debounce of a started search pass and the search finish, and
  /// the sheet finish its switch from the skeleton to its content.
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
}

Future<_MapTab> _open(WidgetTester tester, {bool online = true}) async {
  tester.view.physicalSize = const Size(1080, 2000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  final platform = FakeMapPlatform.install();
  final backend = MapBackend();
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      apiProvider.overrideWith(() => MapStubApi(backend)),
      authProvider.overrideWith(MapStubAuth.new),
      trailLibraryProvider.overrideWith(() => MapStubLibrary(const [])),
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

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(
          body: MapScreen(
            initialCenter: ml.Geographic(lat: 47, lon: 11),
            initialZoom: 9,
          ),
        ),
      ),
    ),
  );
  final tab = _MapTab(tester, container, backend, platform);
  await tab.settle();
  return tab;
}

void main() {
  testWidgets(
    'offline from the start the map is there and nothing is searched',
    (tester) async {
      final tab = await _open(tester, online: false);

      expect(find.byType(TrailCollectionMap), findsOneWidget);
      expect(tab.platform.created, hasLength(1));
      expect(find.byType(WandererOfflineState), findsNothing);
      expect(offlineSheetIcon, findsOneWidget);
      expect(tab.backend.searches, 0);
    },
  );

  testWidgets('losing the connection leaves the map alone', (tester) async {
    final tab = await _open(tester);
    final map = tab.map;
    expect(tab.backend.searches, 2);

    await tab.goOffline();
    await tab.settle();

    expect(offlineSheetIcon, findsOneWidget);
    expect(tab.platform.created, [map]);
    expect(map.cameraCalls, isEmpty);
    expect(map.styles, isEmpty);
    expect(tab.backend.searches, 2);
  });

  testWidgets(
    'the return of the connection reloads the map and searches once',
    (tester) async {
      final tab = await _open(tester);
      final map = tab.map;
      expect(map.fakeStyle.sourceIds, [kClusterSourceId]);
      await tab.goOffline();
      await tab.settle();

      await tab.goOnline();
      await tab.settle();

      expect(map.styles, hasLength(1));
      expect(map.fakeStyle.sourceIds, [kClusterSourceId]);
      expect(tab.platform.created, [map]);
      expect(map.cameraCalls, isEmpty);
      expect(tab.backend.count(clusterPath), 2);
      expect(tab.backend.count(trailPath), 2);
      expect(offlineSheetIcon, findsNothing);
    },
  );

  testWidgets('the sheet shows its loading skeleton while the searches run', (
    tester,
  ) async {
    final tab = await _open(tester);
    await tab.goOffline();
    await tab.settle();

    tab.backend.holdTrailSearch = Completer<void>();
    await tab.goOnline();
    await tab.settle();

    expect(find.byType(WandererOfflineState), findsNothing);
    expect(tab.sheetIsSkeleton, isTrue);

    tab.backend.holdTrailSearch!.complete();
    await tab.settle();
    expect(tab.sheetIsSkeleton, isFalse);
  });

  testWidgets('a filter change while offline searches nothing and fails '
      'nowhere', (tester) async {
    final tab = await _open(tester);
    await tab.goOffline();
    final before = tab.backend.searches;

    tab.container
        .read(trailFilterProvider('map').notifier)
        .updateFilter((f) => f.copyWith(liked: !(f.liked ?? false)));
    await tab.settle();

    expect(tab.backend.searches, before);
    final trails = tab.container.read(
      mapTrailSearchProvider(authorId: null, filterId: 'map'),
    );
    final clusters = tab.container.read(
      mapClusterSearchProvider(authorId: null, filterId: 'map'),
    );
    expect(trails.hasError, isFalse);
    expect(clusters.hasError, isFalse);
    expect(offlineSheetIcon, findsOneWidget);
  });

  testWidgets('offline, a map that stops moving checks the server once, and '
      'finding it brings the map back', (tester) async {
    final tab = await _open(tester);
    await tab.goOffline();
    await tab.settle();

    tab.map.emit(const ml.MapEventCameraIdle());
    await tab.settle();

    expect(tab.backend.count(healthPath), 1);
    expect(tab.map.styles, hasLength(1));
    expect(offlineSheetIcon, findsNothing);
  });

  testWidgets('online, a map that stops moving checks nothing', (tester) async {
    final tab = await _open(tester);

    tab.map.emit(const ml.MapEventCameraIdle());
    await tab.settle();

    expect(tab.backend.count(healthPath), 0);
  });
}
