import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gpx/gpx.dart';

/// The most a track may be once gunzipped: 64 MiB. The same cap as the server
/// encoder and the web reader. It bounds a decompression bomb: a few kilobytes
/// of gzip can inflate to gigabytes, so the size is checked while inflating,
/// never after.
const int maxTrackBytes = 64 * 1024 * 1024;

/// The gunzipped track passed [maxTrackBytes].
class TrackTooLarge implements Exception {
  const TrackTooLarge([this.message = 'The track is larger than the cap']);

  final String message;

  @override
  String toString() => 'TrackTooLarge: $message';
}

/// The body is not a wanderer track: not gzip, not JSON, not a
/// FeatureCollection with the wanderer marker, or a coordinate is not a number.
class TrackFormatException implements Exception {
  const TrackFormatException(this.message);

  final String message;

  @override
  String toString() => 'TrackFormatException: $message';
}

/// Collects chunks into a buffer and throws [TrackTooLarge] before the total
/// would pass [cap].
class _CappedSink implements Sink<List<int>> {
  _CappedSink(this.cap);

  final int cap;
  final BytesBuilder _out = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (_out.length + data.length > cap) {
      throw TrackTooLarge('The track is larger than $cap bytes');
    }
    _out.add(data);
  }

  @override
  void close() {}

  Uint8List takeBytes() => _out.takeBytes();
}

/// Gunzips [bytes], throwing [TrackTooLarge] as soon as the output would pass
/// [cap].
///
/// Always the chunked decoder into a capped sink, never the one-shot
/// `gzip.decode`: that one inflates the whole body into memory before anyone
/// can look at its size. A truncated or non-gzip body throws a
/// [FormatException] or [TrackFormatException].
Uint8List gunzipCapped(List<int> bytes, {int cap = maxTrackBytes}) {
  final sink = _CappedSink(cap);
  final conversion = gzip.decoder.startChunkedConversion(sink);
  try {
    conversion.add(bytes);
    conversion.close();
  } on TrackTooLarge {
    rethrow;
  } on FormatException catch (e) {
    throw TrackFormatException('Not a gzip body: ${e.message}');
  } on ArgumentError catch (e) {
    throw TrackFormatException('Not a gzip body: $e');
  }
  return sink.takeBytes();
}

/// A decoded server track: the line as a [Gpx] the existing widgets draw, and
/// the server's elevation marker ("file", "dem" or "none").
class DecodedTrack {
  const DecodedTrack({required this.gpx, required this.elevation});

  final Gpx gpx;
  final String elevation;
}

const _elevationMarkers = {'file', 'dem', 'none'};

/// Decodes the body of `GET /trail/{id}/track` into a [DecodedTrack].
///
/// Top-level so it can run in `compute()`. Throws [TrackTooLarge] for a body
/// that gunzips past [maxTrackBytes] and [TrackFormatException] for anything
/// that is not a wanderer track.
DecodedTrack decodeTrack(Uint8List bytes) {
  final raw = gunzipCapped(bytes);

  final Object? json;
  try {
    json = jsonDecode(utf8.decode(raw));
  } on FormatException catch (e) {
    throw TrackFormatException('The track is not JSON: ${e.message}');
  }

  if (json is! Map<String, dynamic> || json['type'] != 'FeatureCollection') {
    throw const TrackFormatException('The track is not a FeatureCollection');
  }
  final features = json['features'];
  if (features is! List) {
    throw const TrackFormatException('The track has no features list');
  }
  final marker = json['wanderer'];
  final elevation = marker is Map<String, dynamic> ? marker['elevation'] : null;
  if (elevation is! String || !_elevationMarkers.contains(elevation)) {
    throw const TrackFormatException('The track has no elevation marker');
  }

  final segments = <Trkseg>[];
  String? name;
  for (final feature in features) {
    if (feature is! Map<String, dynamic>) continue;
    final geometry = feature['geometry'];
    if (geometry is! Map<String, dynamic> || geometry['type'] != 'LineString') {
      continue;
    }
    final coordinates = geometry['coordinates'];
    if (coordinates is! List) {
      throw const TrackFormatException('A LineString has no coordinates');
    }
    final properties = feature['properties'];
    if (name == null &&
        properties is Map<String, dynamic> &&
        properties['name'] is String) {
      name = properties['name'] as String;
    }
    final times = _timesOf(properties);

    final points = <Wpt>[];
    for (var i = 0; i < coordinates.length; i++) {
      final position = coordinates[i];
      if (position is! List ||
          position.length < 2 ||
          position[0] is! num ||
          position[1] is! num ||
          (position.length > 2 && position[2] != null && position[2] is! num)) {
        throw const TrackFormatException('A coordinate is not a number');
      }
      final ele = position.length > 2
          ? (position[2] as num?)?.toDouble()
          : null;
      final time = i < times.length && times[i] is String
          ? DateTime.tryParse(times[i] as String)
          : null;
      points.add(
        Wpt(
          lat: (position[1] as num).toDouble(),
          lon: (position[0] as num).toDouble(),
          ele: ele,
          time: time,
        ),
      );
    }
    segments.add(Trkseg(trkpts: points));
  }

  final gpx = Gpx();
  gpx.trks = [Trk(name: name, trksegs: segments)];
  return DecodedTrack(gpx: gpx, elevation: elevation);
}

List<dynamic> _timesOf(Object? properties) {
  if (properties is! Map<String, dynamic>) return const [];
  final coordinateProperties = properties['coordinateProperties'];
  if (coordinateProperties is! Map<String, dynamic>) return const [];
  final times = coordinateProperties['times'];
  return times is List ? times : const [];
}
