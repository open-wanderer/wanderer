import 'package:flutter_test/flutter_test.dart';
import 'package:gpx/gpx.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/route/track_transforms.dart';

void main() {
  group('withTransformedTrack', () {
    Gpx track(List<(double, double, double)> points) => Gpx()
      ..trks = [
        Trk(
          trksegs: [
            Trkseg(
              trkpts: [
                for (final (lat, lon, ele) in points)
                  Wpt(lat: lat, lon: lon, ele: ele),
              ],
            ),
          ],
        ),
      ];

    final waypoint = Waypoint(
      id: '',
      localKey: 'wp-1',
      lat: 47.0,
      lon: 11.0,
      created: DateTime(2026),
      updated: DateTime(2026),
    );

    Trail buildCapture() => Trail(
      id: '',
      name: 'Morning loop',
      description: 'typed by the user',
      created: DateTime(2026),
      updated: DateTime(2026),
      movingDuration: 1800,
      category: 'hiking',
      difficulty: TrailDifficulty.moderate,
      originalGpxData: '<gpx>original</gpx>',
      expand: TrailExpand(
        gpxData: '<gpx>original</gpx>',
        waypointsViaTrail: [waypoint],
      ),
    );

    test('takes the track and its metrics, keeps everything the user set', () {
      final gpx = track([(47.0, 11.0, 500), (47.01, 11.0, 600)]);
      final transformed = (
        gpx: gpx,
        xml: '<gpx>heights</gpx>',
        followsRoads: false,
        terrainPreview: true,
      );
      final measured = trailFromGpx(gpx);

      final result = withTransformedTrack(
        buildCapture(),
        transformed,
        measured: measured,
      );

      expect(result.expand?.gpxData, '<gpx>heights</gpx>');
      expect(result.expand?.gpx, same(gpx));
      expect(result.distance, measured.distance);
      expect(result.elevationGain, measured.elevationGain);
      expect(result.maxLat, measured.maxLat);
      expect(result.trackFollowsRoads, isFalse);

      expect(result.name, 'Morning loop');
      expect(result.description, 'typed by the user');
      expect(result.category, 'hiking');
      expect(result.difficulty, TrailDifficulty.moderate);
      expect(result.movingDuration, 1800);
      expect(result.expand?.waypointsViaTrail, [waypoint]);
      expect(result.originalGpxData, '<gpx>original</gpx>');
    });

    test('switching both off again restores the original metrics', () {
      final original = track([(47.0, 11.0, 500), (47.01, 11.0, 520)]);
      final heights = track([(47.0, 11.0, 500), (47.01, 11.0, 700)]);
      final capture = buildCapture();

      final on = withTransformedTrack(capture, (
        gpx: heights,
        xml: '<gpx>heights</gpx>',
        followsRoads: false,
        terrainPreview: true,
      ), measured: trailFromGpx(heights));
      final off = withTransformedTrack(on, (
        gpx: original,
        xml: '<gpx>original</gpx>',
        followsRoads: false,
        terrainPreview: false,
      ), measured: trailFromGpx(original));

      expect(off.elevationGain, trailFromGpx(original).elevationGain);
      expect(off.expand?.gpxData, '<gpx>original</gpx>');
      expect(off.trackFollowsRoads, isFalse);
    });
  });

  Gpx line(List<(double, double, double?)> points) => Gpx()
    ..trks = [
      Trk(
        trksegs: [
          Trkseg(
            trkpts: [
              for (final (lat, lon, ele) in points)
                Wpt(lat: lat, lon: lon, ele: ele),
            ],
          ),
        ],
      ),
    ];

  group('snapKeepsElevation', () {
    TransformedTrack snapped({required bool roads, required bool heights}) =>
        (gpx: Gpx(), xml: '', followsRoads: roads, terrainPreview: heights);
    final withEle = line([(47, 11, 500), (47.1, 11, 600)]);
    final withoutEle = line([(47, 11, null), (47.1, 11, null)]);

    test('refuses a snap whose preview would drop the elevation', () {
      final track = snapped(roads: true, heights: false);
      expect(snapKeepsElevation(track, source: withEle), isFalse);
      expect(snapKeepsElevation(track, source: withoutEle), isTrue);
    });

    test('needs the snap itself, not only a preview', () {
      final track = snapped(roads: false, heights: true);
      expect(snapKeepsElevation(track, source: withEle), isFalse);
    });
  });

  group('withSavedTrack', () {
    Waypoint waypoint(String id, double distance) => Waypoint(
      id: id,
      lat: 47.0,
      lon: 11.0,
      distanceFromStart: distance,
      created: DateTime(2026),
      updated: DateTime(2026),
    );

    // Distance and elevation differ from what the file yields on purpose.
    final saved = Trail(
      id: 'trail-1',
      name: 'Morning loop',
      created: DateTime(2026),
      updated: DateTime(2026),
      distance: 1234,
      elevationGain: 77,
      expand: TrailExpand(
        gpx: line([(47, 11, 500), (47.01, 11, 600)]),
        gpxData: '<gpx>saved</gpx>',
        waypointsViaTrail: [waypoint('wp-1', 42)],
      ),
    );

    Trail snap(Trail trail) {
      final gpx = line([(47, 11, 510), (47.02, 11, 620)]);
      return withTransformedTrack(trail, (
        gpx: gpx,
        xml: '<gpx>snapped</gpx>',
        followsRoads: true,
        terrainPreview: true,
      ), measured: trailFromGpx(gpx)).copyWith(stagedElevationSource: 'dem');
    }

    test('undoes a snap exactly, leaving no unsaved change', () {
      final snapped = snap(saved);
      final moved = snapped.copyWith(
        expand: snapped.expand!.copyWith(
          waypointsViaTrail: [waypoint('wp-1', 99)],
        ),
      );
      expect(moved, isNot(saved));

      expect(withSavedTrack(moved, saved: saved), saved);
    });

    test('keeps edits made while the snap was on', () {
      final edited = snap(saved).copyWith(name: 'Evening loop');
      final result = withSavedTrack(edited, saved: saved);

      expect(result.name, 'Evening loop');
      expect(result.distance, 1234);
      expect(result.expand?.gpxData, '<gpx>saved</gpx>');
      expect(result.stagedElevationSource, isNull);
    });

    test('a trail saved on the device gets its staged source back', () {
      final pending = saved.copyWith(stagedElevationSource: 'file');

      expect(
        withSavedTrack(snap(pending), saved: pending).stagedElevationSource,
        'file',
      );
    });
  });
}
