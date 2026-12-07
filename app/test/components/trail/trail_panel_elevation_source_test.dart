import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/components/trail/trail_panel.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/gpx/conversion.dart';

// A track the server marked "none" has no elevation to chart: the map line
// still draws, the chart and its toggle do not.

const _gpxText = '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
  <trk><trkseg>
    <trkpt lat="47.0" lon="11.0"></trkpt>
    <trkpt lat="47.001" lon="11.001"></trkpt>
  </trkseg></trk>
</gpx>''';

Trail _trail({TrailExpand? expand}) => Trail.empty().copyWith(expand: expand);

void main() {
  group('showsElevationChart', () {
    test('is false for a trail without expand', () {
      expect(showsElevationChart(_trail()), isFalse);
    });

    test('is false for a trail whose expand has no gpx', () {
      expect(showsElevationChart(_trail(expand: const TrailExpand())), isFalse);
    });

    test('is false for a gpx with elevation source none', () {
      final trail = _trail(
        expand: TrailExpand(
          gpx: parseGpxSafely(_gpxText),
          elevationSource: 'none',
        ),
      );
      expect(showsElevationChart(trail), isFalse);
    });

    test('is true for a gpx with elevation source file, dem or null', () {
      for (final source in ['file', 'dem', null]) {
        final trail = _trail(
          expand: TrailExpand(
            gpx: parseGpxSafely(_gpxText),
            elevationSource: source,
          ),
        );
        expect(showsElevationChart(trail), isTrue, reason: 'source $source');
      }
    });
  });

  group('the chart is gated by showsElevationChart (source gate)', () {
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

    test('trail_panel.dart and trail_detail_map_screen.dart call it', () {
      expect(
        codeOnly('lib/components/trail/trail_panel.dart')
            .contains('showsElevationChart('),
        isTrue,
      );
      expect(
        codeOnly('lib/routes/trail_detail_map_screen.dart')
            .contains('showsElevationChart('),
        isTrue,
      );
    });
  });
}
