import 'package:gpx/gpx.dart';
import 'package:maplibre/maplibre.dart' show Geographic;
import 'package:wanderer/util/gpx/conversion.dart'
    show hasUsablePosition, haversineMeters, measuredTracks, plannedRouteYear;

/// Without positions for this long, the recording was interrupted. While it
/// runs, a walking user produces a position every few seconds. In the damaged
/// recording of issue #1321, the gaps that mattered were all longer.
const _minGapTime = Duration(minutes: 1);

/// A straight line shorter than this hides nothing worth showing: it is little
/// more than somebody walks in [_minGapTime]. It also keeps a rest from
/// counting as a gap, since GPS noise on a still phone stays well within it.
const _minGapMeters = 100.0;

/// Whether the way from [before] to [after] was not recorded.
///
/// A planned route is never interrupted. Its times only carry durations, and a
/// straight leg of it can be long.
bool isRecordingGap(Wpt before, Wpt after) {
  final from = before.time;
  final to = after.time;
  if (from == null || to == null) return false;
  if (from.toUtc().year == plannedRouteYear) return false;
  return to.difference(from) >= _minGapTime &&
      haversineMeters(before, after) >= _minGapMeters;
}

/// Splits [points] before every index in [segmentStarts], which has to be in
/// ascending order. Without any, the only segment is [points] itself.
List<List<T>> splitSegments<T>(List<T> points, List<int> segmentStarts) {
  final segments = <List<T>>[];
  var from = 0;
  for (final start in segmentStarts) {
    if (start <= from || start >= points.length) continue;
    segments.add(points.sublist(from, start));
    from = start;
  }
  segments.add(from == 0 ? points : points.sublist(from));
  return segments;
}

/// [lines] as a GeoJSON object for a map source. Lines of a single point are
/// left out: GeoJSON requires two, and MapLibre rejects the whole source
/// otherwise. Without any line left, the result is valid and draws nothing.
Map<String, Object?> linesGeoJson(Iterable<List<Geographic>> lines) => {
  'type': 'FeatureCollection',
  'features': <Object?>[
    for (final line in lines)
      if (line.length >= 2)
        <String, Object?>{
          'type': 'Feature',
          'properties': <String, Object?>{},
          'geometry': <String, Object?>{
            'type': 'LineString',
            'coordinates': <List<double>>[
              for (final p in line) <double>[p.lon, p.lat],
            ],
          },
        },
  ],
};

extension GpxLines on Gpx {
  /// The track as the lines to draw on a map, interrupted where the recording
  /// was.
  ///
  /// Not simply one line per segment: in memory, every leg of a planned route
  /// is a segment of its own, and those belong together.
  List<List<Geographic>> get lines {
    final lines = <List<Geographic>>[];
    Wpt? last;
    for (final track in measuredTracks(this)) {
      for (final segment in track.trksegs) {
        final points = segment.trkpts.where(hasUsablePosition).toList();
        if (points.isEmpty) continue;
        if (last == null || isRecordingGap(last, points.first)) lines.add([]);
        lines.last.addAll(
          points.map((p) => Geographic(lat: p.lat!, lon: p.lon!)),
        );
        last = points.last;
      }
    }
    return lines;
  }
}
