import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/trail_panel.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/gpx/conversion.dart';

// The detail panel's timeline total is the stored distance, not a Dart
// re-measure of the parsed gpx.

const _twoPointGpx = '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
  <trk><trkseg>
    <trkpt lat="47.0" lon="11.0"><ele>500</ele></trkpt>
    <trkpt lat="47.001" lon="11.001"><ele>510</ele></trkpt>
  </trkseg></trk>
</gpx>''';

void main() {
  group('timelineTotalDistance', () {
    test('is null when the trail has no expand', () {
      final trail = Trail.empty().copyWith(distance: 4321, expand: null);

      expect(timelineTotalDistance(trail), isNull);
    });

    test('is null when expand carries no parsed gpx', () {
      final trail = Trail.empty().copyWith(
        distance: 4321,
        expand: const TrailExpand(),
      );

      expect(timelineTotalDistance(trail), isNull);
    });

    test('returns the stored distance when a parsed gpx is present, even when '
        'the gpx measures differently', () {
      final gpx = parseGpxSafely(_twoPointGpx);
      final trail = Trail.empty().copyWith(
        distance: 4321,
        expand: TrailExpand(gpx: gpx),
      );

      // The two points are ~130 m apart; the stored 4321 must win.
      expect(timelineTotalDistance(trail), 4321);
    });
  });

  group('Dart measuring is not used for the panel (source gate)', () {
    String codeOnly(String path) {
      final file = File(path);
      expect(
        file.existsSync(),
        isTrue,
        reason: 'Run with `app/` as the working directory.',
      );
      return file
          .readAsStringSync()
          .split('\n')
          .where((line) => !RegExp(r'^\s*//').hasMatch(line))
          .join('\n');
    }

    test('trail_panel.dart neither calls computeTrailMetrics nor memoizes '
        'with an Expando', () {
      final source = codeOnly('lib/components/trail/trail_panel.dart');

      expect(source.contains('computeTrailMetrics('), isFalse);
      expect(source.contains('Expando<'), isFalse);
      expect(
        source.contains('totalDistance: timelineTotalDistance(trail)'),
        isTrue,
        reason: 'TrailTimeline must be fed the stored distance.',
      );
    });

    test('elevation_profile.dart reads the stored gain and loss when a trail '
        'is passed', () {
      final source = codeOnly('lib/components/trail/elevation_profile.dart');

      expect(source.contains('trail.elevationGain'), isTrue);
      expect(source.contains('trail.elevationLoss'), isTrue);
      // The live recording and route planner views (no stored trail) still
      // measure with Dart.
      expect(source.contains('computeTrailMetrics('), isTrue);
    });
  });
}
