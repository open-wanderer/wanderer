import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/components/map/map_marker_gestures.dart';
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
import 'package:wanderer/provider/trail/subcategory_provider.dart';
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

/// A pumped [MapScreen] on a fake native map that lays out its children.
class _MapTab {
  _MapTab(this.tester, this.container, this.backend, this.platform, this.stub);

  final WidgetTester tester;
  final ProviderContainer container;
  final MapBackend backend;
  final FakeMapPlatform platform;
  final MapStubLibrary stub;

  FakeMapState get map => platform.map;

  /// Lets the debounce of a started search pass and the search finish.
  Future<void> settle() => tester.pump(const Duration(seconds: 1));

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
}) async {
  tester.view.physicalSize = const Size(1080, 2000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);

  final platform = FakeMapPlatform.install(renderChildren: true);
  final backend = MapBackend();
  if (holdClusterSearch) backend.holdClusterSearch = Completer<void>();
  final stub = MapStubLibrary(_library);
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
  final tab = _MapTab(tester, container, backend, platform, stub);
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
}
