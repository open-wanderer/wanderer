import 'package:flutter_test/flutter_test.dart';
import 'package:gpx/gpx.dart';
import 'package:maplibre/maplibre.dart' show Geographic;
import 'package:wanderer/util/gpx/conversion.dart';
import 'package:wanderer/util/gpx/gpx.dart';
import 'package:wanderer/util/gpx/recording_gap.dart';

final _start = DateTime.utc(2026, 6, 1, 8);

/// A point [meters] north of the start, [seconds] after it.
Wpt _at(double meters, int seconds, {DateTime? start}) => Wpt(
  lat: 40 + meters / 111195,
  lon: -30,
  ele: 100,
  time: (start ?? _start).add(Duration(seconds: seconds)),
);

void main() {
  group('isRecordingGap', () {
    test('needs both a long time and a long way', () {
      final before = _at(0, 0);
      expect(isRecordingGap(before, _at(500, 400)), isTrue);
      expect(isRecordingGap(before, _at(20, 3600)), isFalse, reason: 'a rest');
      expect(isRecordingGap(before, _at(500, 30)), isFalse, reason: 'a ride');
    });

    test('is never found without times or in a planned route', () {
      final planned = DateTime.utc(plannedRouteYear);
      expect(
        isRecordingGap(
          _at(0, 0, start: planned),
          _at(900, 700, start: planned),
        ),
        isFalse,
      );
      expect(
        isRecordingGap(Wpt(lat: 40, lon: -30), Wpt(lat: 41, lon: -30)),
        isFalse,
      );
    });
  });

  group('splitSegments', () {
    test('without a start, returns the very same list', () {
      final points = [1, 2, 3];
      expect(splitSegments(points, const []).single, same(points));
    });

    test('splits before each start and ignores those outside', () {
      expect(splitSegments([0, 1, 2, 3, 4], [-2, 0, 2, 4, 5, 9]), [
        [0, 1],
        [2, 3],
        [4],
      ]);
    });
  });

  group('a recording with a gap', () {
    final points = [_at(0, 0), _at(10, 8), _at(600, 500), _at(610, 508)];
    final gpx = buildGpxFromPoints(points, segmentStarts: [2]);

    test('is saved as one track with two segments', () {
      final saved = parseGpxSafely(serializeGpxToXml(gpx));

      expect(saved.trks, hasLength(1));
      expect(saved.trks.single.trksegs.map((s) => s.trkpts.length), [2, 2]);
      expect(saved.lines.map((line) => line.length), [2, 2]);
    });

    test('keeps its distance, date and start; the gap is not walking time', () {
      final trail = trailFromGpx(gpx);
      final joined = trailFromGpx(buildGpxFromPoints(points));

      expect(trail.distance, joined.distance);
      expect(trail.date, joined.date);
      expect(trail.lat, joined.lat);
      expect(trail.duration, 16);
    });
  });

  test('the legs of a planned route are drawn as one line', () {
    final planned = DateTime.utc(plannedRouteYear);
    final gpx = Gpx()
      ..trks = [
        Trk(
          trksegs: [
            Trkseg(trkpts: [_at(0, 0, start: planned)]),
            Trkseg(
              trkpts: [
                _at(900, 700, start: planned),
                _at(1800, 1400, start: planned),
              ],
            ),
          ],
        ),
      ];

    expect(gpx.lines.single, hasLength(3));
  });

  test('linesGeoJson leaves out lines of fewer than two points', () {
    const a = Geographic(lat: 1, lon: 2);
    const b = Geographic(lat: 3, lon: 4);

    expect(linesGeoJson(const [])['features'], isEmpty);
    final features =
        linesGeoJson(const [
              [a],
              [a, b],
            ])['features']!
            as List;
    expect((features.single as Map)['geometry'], {
      'type': 'LineString',
      'coordinates': [
        [2.0, 1.0],
        [4.0, 3.0],
      ],
    });
  });
}
