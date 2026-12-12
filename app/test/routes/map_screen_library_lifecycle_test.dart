import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:wanderer/components/map/cluster_layer.dart';
import 'package:wanderer/components/map/map_marker_gestures.dart';
import 'package:wanderer/components/trail/trail_list_item.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/util/geo/polyline.dart';

import 'map_test_support.dart';

const _start = ml.LngLatBounds(
  longitudeWest: 10,
  longitudeEast: 12,
  latitudeSouth: 46,
  latitudeNorth: 48,
);

const _aroundC = ml.LngLatBounds(
  longitudeWest: 10.4,
  longitudeEast: 10.6,
  latitudeSouth: 46.4,
  latitudeNorth: 46.6,
);

/// Close enough for trail A and trail B to be separate markers, with A in the
/// upper half of the screen where the sheet does not reach.
const _aroundAB = ml.LngLatBounds(
  longitudeWest: 10.9995,
  longitudeEast: 11.0005,
  latitudeSouth: 46.9993,
  latitudeNorth: 47.0003,
);

/// Trail A and B lie 0.0001 degrees apart and form one cluster at the start
/// zoom; C is far from both. Newest first the order is A, B, C.
List<Trail> _library() => [
  libraryTrail(
    'trail-a',
    lat: 47.0,
    lon: 11.0,
    name: 'Trail A',
    created: DateTime(2024, 1, 3),
  ),
  libraryTrail(
    'trail-b',
    lat: 47.0001,
    lon: 11.0001,
    name: 'Trail B',
    created: DateTime(2024, 1, 2),
  ),
  libraryTrail(
    'trail-c',
    lat: 46.5,
    lon: 10.5,
    name: 'Trail C',
    created: DateTime(2024, 1, 1),
  ),
];

/// Taps the marker the map draws at [lat], [lon].
Future<void> _tapMarkerAt(MapTab tab, double lat, double lon) async {
  final box = tab.map.context.findRenderObject() as RenderBox;
  final local = tab.map.toScreenLocation(ml.Geographic(lat: lat, lon: lon));
  await tab.tester.tapAt(box.localToGlobal(local));
  await tab.settle();
}

List<Object?> _sourceIds(MapTab tab) => tab
    .featuresOf(tab.lastClusterWrite)
    .map((f) => (f['properties'] as Map)['id'])
    .toList();

void main() {
  testWidgets('one walk through the tab across a drop and a return', (
    tester,
  ) async {
    final line = PolylineUtil.encode(const [
      ml.Geographic(lat: 46.9999, lon: 10.9999),
      ml.Geographic(lat: 47.0001, lon: 11.0001),
    ]);
    final tab = await openMapTab(
      tester,
      library: _library(),
      hits: [
        trailHit('srv-1', name: 'Server one', lat: 47.4, lon: 11.6),
        trailHit('trail-a', name: 'Server A', lat: 47.0, lon: 11.0),
      ],
      features: [
        clusterPoint('srv-1', lat: 47.4, lon: 11.6),
        clusterPoint('trail-a', lat: 47.0, lon: 11.0),
      ],
      storedLines: {'trail-a': line},
    );

    // Online: the server's results.
    expect(tab.rowIds, ['srv-1', 'trail-a']);
    expect(_sourceIds(tab), ['srv-1', 'trail-a']);
    expect(offlineSheetIcon, findsNothing);
    expect(tab.map.cameraCalls, isEmpty);

    // A trail only the server knows is selected, then the connection drops.
    await _tapMarkerAt(tab, 47.4, 11.6);
    expect(tab.selected?.id, 'srv-1');
    expect(tab.map.cameraCalls, isEmpty);
    final searches = tab.backend.searches;

    await tab.goOffline();
    await tab.settle();

    expect(tab.selected, isNull);
    expect(tab.sheetHidden, isFalse);
    expect(tab.rowIds, ['trail-a', 'trail-b', 'trail-c']);
    expect(offlineSheetIcon, findsOneWidget);
    expect(find.text('3 ${tab.l10n.trail(3)}'), findsOneWidget);
    final features = tab.featuresOf(tab.lastClusterWrite);
    expect(features, hasLength(2));
    expect(
      features.map((f) => (f['properties'] as Map)['point_count']),
      unorderedEquals([2, 1]),
    );
    expect(tab.map.cameraCalls, isEmpty);
    expect(tab.backend.searches, searches);

    // Offline, a pan changes the list and the source without a request.
    await tab.panTo(_aroundC);

    expect(tab.rowIds, ['trail-c']);
    expect(find.text('1 ${tab.l10n.trail(1)}'), findsOneWidget);
    expect(_sourceIds(tab), ['trail-c']);
    expect(tab.backend.searches, searches);
    expect(tab.map.cameraCalls, isEmpty);

    // Back at the start, a tap on the cluster of A and B zooms in.
    await tab.panTo(_start);
    expect(tab.rowIds, ['trail-a', 'trail-b', 'trail-c']);

    tab.map.clusterHits = const [
      ml.RenderedFeature(id: 1, properties: {'cluster': true}),
    ];
    tab.map.emit(
      const ml.MapEventClick(
        point: ml.Geographic(lat: 47.0, lon: 11.0),
        screenPoint: Offset(270, 1000),
      ),
    );
    await tab.settle();
    tab.map.clusterHits = const [];
    expect(tab.map.cameraCalls, ['animateCamera']);

    await tab.panTo(_aroundAB, zoom: 17);

    expect(tab.rowIds, ['trail-a', 'trail-b']);
    expect(_sourceIds(tab), unorderedEquals(['trail-a', 'trail-b']));
    expect(find.byType(MapMarkerGestures), findsNWidgets(2));
    expect(tab.backend.searches, searches);

    // A marker shows its card and route, and the card opens the trail.
    await _tapMarkerAt(tab, 47.0, 11.0);

    expect(tab.selected?.id, 'trail-a');
    expect(tab.sheetHidden, isTrue);
    expect(tab.lines, isNotEmpty);
    expect(tab.map.cameraCalls, ['animateCamera', 'fitBounds']);

    await tester.tap(find.byType(TrailListItem));
    await tester.pump(const Duration(seconds: 1));
    expect(tab.location, '/trail/trail-a');

    tab.router.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(tab.location, '/');
    expect(tab.selected?.id, 'trail-a');
    expect(tab.lines, isNotEmpty);
    expect(tab.map.cameraCalls, ['animateCamera', 'fitBounds']);

    // The connection returns while both server searches are still open.
    tab.backend.holdTrailSearch = Completer<void>();
    tab.backend.holdClusterSearch = Completer<void>();
    await tab.goOnline();
    await tab.settle();

    expect(tab.sheetIsSkeleton, isTrue);
    expect(tab.rowIds, isNotEmpty);
    expect(tab.rowIds, everyElement('mock-trail-id'));
    expect(find.text('Server one'), findsNothing);
    expect(find.text('Trail B'), findsNothing);
    expect(tab.featuresOf(tab.lastClusterWrite), isEmpty);
    expect(tab.selected?.id, 'trail-a');
    expect(tab.lines, isNotEmpty);
    expect(tab.map.cameraCalls, ['animateCamera', 'fitBounds']);

    tab.backend.holdTrailSearch!.complete();
    tab.backend.holdClusterSearch!.complete();
    await tab.settle();

    expect(tab.sheetIsSkeleton, isFalse);
    expect(tab.rowIds, ['srv-1', 'trail-a']);
    expect(_sourceIds(tab), ['srv-1', 'trail-a']);
    expect(offlineSheetIcon, findsNothing);
    expect(tab.selected?.id, 'trail-a');
    expect(tab.lines, isNotEmpty);
    expect(tab.map.cameraCalls, ['animateCamera', 'fitBounds']);

    // A drop, a return and a drop before anything is drawn in between.
    final status = tab.container.read(onlineStatusProvider.notifier);
    status.markOffline();
    await tester.pump();
    status.markOnline();
    await tester.pump();
    status.markOffline();
    await tab.settle();

    expect(offlineSheetIcon, findsOneWidget);
    expect(tab.rowIds, ['trail-a', 'trail-b']);
    expect(_sourceIds(tab), unorderedEquals(['trail-a', 'trail-b']));
    expect(tab.selected?.id, 'trail-a');
    expect(tab.lines, isNotEmpty);
    expect(tab.map.cameraCalls, ['animateCamera', 'fitBounds']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a library that is emptied offline empties the map and the '
      'sheet', (tester) async {
    final tab = await openMapTab(tester, online: false, library: _library());
    expect(tab.rowIds, ['trail-a', 'trail-b', 'trail-c']);
    expect(find.byType(MapMarkerGestures), findsOneWidget);

    tab.stub.replace(const []);
    await tab.settle();

    expect(tab.rowIds, isEmpty);
    expect(find.text(tab.l10n.no_trails_found), findsOneWidget);
    expect(tab.featuresOf(tab.lastClusterWrite), isEmpty);
    expect(find.byType(MapMarkerGestures), findsNothing);
    expect(tab.backend.searches, 0);
  });

  testWidgets('offline with a style that has no tile source the library '
      'clusters and markers still reach the map', (tester) async {
    final tab = await openMapTab(
      tester,
      online: false,
      library: _library(),
      styleJson: jsonEncode({
        'version': 8,
        'sources': <String, Object>{},
        'layers': [
          {
            'id': 'background',
            'type': 'background',
            'paint': {'background-color': '#e8e8e8'},
          },
        ],
      }),
    );

    expect(tab.map.fakeStyle.sourceIds, contains(kClusterSourceId));
    expect(tab.map.fakeStyle.layerIds, isNotEmpty);
    expect(tab.featuresOf(tab.lastClusterWrite), hasLength(2));
    expect(find.byType(MapMarkerGestures), findsOneWidget);
    expect(tab.rowIds, ['trail-a', 'trail-b', 'trail-c']);
    expect(tester.takeException(), isNull);
  });
}
