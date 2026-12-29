import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre/maplibre.dart';
import 'package:wanderer/components/trail/elevation_profile.dart';
import 'package:wanderer/models/route_anchor.dart';
import 'package:wanderer/provider/planned_gpx_provider.dart';
import 'package:wanderer/provider/route_anchor_provider.dart';
import 'package:wanderer/util/gpx/gpx.dart';

// Fixtures — mirrors route_anchor_provider_test.dart's _SeededRouteAnchors
// harness so plannedGpxProvider can be tested against a known shape without
// depending on the mutator methods.

const _profile = 'pedestrian';

const _anchorA = Geographic(lat: 47.000, lon: 9.000);
const _anchorB = Geographic(lat: 47.001, lon: 9.000);
const _anchorC = Geographic(lat: 47.002, lon: 9.000);

const _anchorIdA = 'anchor-a';
const _anchorIdB = 'anchor-b';
const _anchorIdC = 'anchor-c';

class _SeededRouteAnchors extends RouteAnchors {
  _SeededRouteAnchors(this._anchors, this._segments);

  final List<RouteAnchor> _anchors;
  final List<RouteSegment> _segments;
  final String _travelProfile = _profile;

  @override
  RouteAnchorsState build() {
    return RouteAnchorsState(
      anchors: _anchors,
      segments: _segments,
      autoRoutingEnabled: true,
      travelProfile: _travelProfile,
      costingOptions: null,
      undoStack: const [],
      redoStack: const [],
    );
  }
}

ProviderContainer _buildContainer({
  required List<RouteAnchor> anchors,
  required List<RouteSegment> segments,
}) {
  final container = ProviderContainer(
    overrides: [
      routeAnchorsProvider.overrideWith(
        () => _SeededRouteAnchors(anchors, segments),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('plannedGpxProvider', () {
    test('an empty route (0 anchors) yields an empty Gpx', () {
      final container = _buildContainer(anchors: const [], segments: const []);

      final gpx = container.read(plannedGpxProvider);

      expect(gpx.allPoints, isEmpty);
    });

    test(
      'walks the anchor-id chain (A-B-C) in path order, not array order, '
      'and does not duplicate the shared boundary point between segments',
      () {
        // The shared boundary point (_anchorB / _anchorC) must not be
        // duplicated across the A-B and B-C segment appends.
        final anchors = [
          const RouteAnchor(id: _anchorIdA, lat: 47.000, lon: 9.000),
          const RouteAnchor(id: _anchorIdB, lat: 47.001, lon: 9.000),
          const RouteAnchor(id: _anchorIdC, lat: 47.002, lon: 9.000),
        ];
        const midPoint = Geographic(lat: 47.0015, lon: 9.0005);
        // Reversed array order proves the walk follows the
        // beforeAnchorId->afterAnchorId chain, not array index.
        final segments = [
          const RouteSegment(
            beforeAnchorId: _anchorIdB,
            afterAnchorId: _anchorIdC,
            polyline: [_anchorB, midPoint, _anchorC],
            state: SegmentState.routed,
          ),
          const RouteSegment(
            beforeAnchorId: _anchorIdA,
            afterAnchorId: _anchorIdB,
            polyline: [_anchorA, _anchorB],
            state: SegmentState.straight,
          ),
        ];
        final container = _buildContainer(anchors: anchors, segments: segments);

        final gpx = container.read(plannedGpxProvider);

        expect(gpx.allPoints, [_anchorA, _anchorB, midPoint, _anchorC]);
      },
    );

    test('recomputes when routeAnchorsProvider anchors/segments change', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(routeAnchorsProvider.notifier);
      notifier.appendAnchor(_anchorA);

      final before = container.read(plannedGpxProvider);
      expect(before.allPoints, [_anchorA]);

      notifier.appendAnchor(_anchorB);

      final after = container.read(plannedGpxProvider);
      expect(after.allPoints, [_anchorA, _anchorB]);
    });
  });

  group('plannedElevationGpxProvider', () {
    test('the chart gets the elapsed time and distance from the start anchor', () {
      const mid = Geographic(lat: 47.0005, lon: 9.000);
      final container = _buildContainer(
        anchors: const [
          RouteAnchor(id: _anchorIdA, lat: 47.000, lon: 9.000),
          RouteAnchor(id: _anchorIdB, lat: 47.001, lon: 9.000),
          RouteAnchor(id: _anchorIdC, lat: 47.002, lon: 9.000),
        ],
        segments: const [
          RouteSegment(
            beforeAnchorId: _anchorIdA,
            afterAnchorId: _anchorIdB,
            polyline: [_anchorA, mid, _anchorB],
            state: SegmentState.routed,
            durationSeconds: 120,
            elevationProfile: [_anchorA, mid, _anchorB],
            elevations: [500, 510, 520],
          ),
          RouteSegment(
            beforeAnchorId: _anchorIdB,
            afterAnchorId: _anchorIdC,
            polyline: [_anchorB, _anchorC],
            state: SegmentState.routed,
            durationSeconds: 60,
            elevationProfile: [_anchorB, _anchorC],
            elevations: [520, 530],
          ),
        ],
      );

      final points = buildRawTrackPoints(
        container.read(plannedElevationGpxProvider),
      );

      expect([for (final p in points) p.duration.inSeconds], [0, 60, 120, 180]);
      expect([for (final p in points) p.elevationM], [500, 510, 520, 530]);
      expect(points.first.distanceM, 0);
    });
  });
}
