import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/util/gpx/track_file.dart';

Uint8List _gz(Object json) =>
    Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(json))));

Map<String, dynamic> _collection({
  String marker = 'dem',
  List<dynamic>? features,
}) => {
  'type': 'FeatureCollection',
  'features':
      features ??
      [
        {
          'type': 'Feature',
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [11.0, 47.0, 100],
              [11.001, 47.001, 110.5],
            ],
          },
          'properties': {
            'name': 'Morning loop',
            'coordinateProperties': {
              'times': ['2024-05-01T08:00:00Z', null],
            },
          },
        },
        {
          'type': 'Feature',
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [11.002, 47.002],
              [11.003, 47.003],
            ],
          },
          'properties': {},
        },
      ],
  'bbox': [11.0, 47.0, 11.003, 47.003],
  'wanderer': {'v': 1, 'elevation': marker},
};

void main() {
  group('decodeTrack', () {
    test('turns a two-feature collection into two segments', () {
      final decoded = decodeTrack(_gz(_collection()));

      expect(decoded.elevation, 'dem');
      final trk = decoded.gpx.trks.single;
      expect(trk.name, 'Morning loop');
      expect(trk.trksegs, hasLength(2));

      final first = trk.trksegs[0].trkpts;
      expect(first, hasLength(2));
      expect(first[0].lat, 47.0);
      expect(first[0].lon, 11.0);
      expect(first[0].ele, 100);
      expect(first[0].time, DateTime.utc(2024, 5, 1, 8));
      expect(first[1].ele, 110.5);
      expect(first[1].time, isNull);

      final second = trk.trksegs[1].trkpts;
      expect(second[0].lat, 47.002);
      expect(second[0].lon, 11.002);
      expect(second[0].ele, isNull);
      expect(second[0].time, isNull);
    });

    test('carries each elevation marker', () {
      for (final marker in ['file', 'dem', 'none']) {
        expect(decodeTrack(_gz(_collection(marker: marker))).elevation, marker);
      }
    });

    test('rejects an unknown elevation marker', () {
      expect(
        () => decodeTrack(_gz(_collection(marker: 'guess'))),
        throwsA(isA<TrackFormatException>()),
      );
    });

    test('rejects a non-numeric coordinate', () {
      final body = _collection(
        features: [
          {
            'type': 'Feature',
            'geometry': {
              'type': 'LineString',
              'coordinates': [
                ['11.0', 47.0],
              ],
            },
            'properties': {},
          },
        ],
      );
      expect(
        () => decodeTrack(_gz(body)),
        throwsA(isA<TrackFormatException>()),
      );
    });

    test('rejects a gzip of something that is not a FeatureCollection', () {
      expect(
        () => decodeTrack(_gz({'type': 'Feature'})),
        throwsA(isA<TrackFormatException>()),
      );
    });

    test('rejects raw JSON bytes that are not gzip', () {
      final raw = Uint8List.fromList(utf8.encode(jsonEncode(_collection())));
      expect(() => decodeTrack(raw), throwsA(isA<TrackFormatException>()));
    });

    test('rejects a truncated gzip body', () {
      final full = _gz(_collection());
      final cut = Uint8List.sublistView(full, 0, full.length - 12);
      expect(() => decodeTrack(cut), throwsA(isA<TrackFormatException>()));
    });

    test('rejects a gzip of non-JSON bytes', () {
      final body = Uint8List.fromList(gzip.encode(utf8.encode('not json')));
      expect(() => decodeTrack(body), throwsA(isA<TrackFormatException>()));
    });
  });

  group('gunzipCapped', () {
    test('throws TrackTooLarge for a body that gunzips past 64 MiB', () {
      final bomb = Uint8List.fromList(
        gzip.encode(Uint8List(maxTrackBytes + 1024 * 1024)),
      );
      expect(bomb.length, lessThan(maxTrackBytes));
      expect(() => gunzipCapped(bomb), throwsA(isA<TrackTooLarge>()));
    });

    test('returns a body exactly at the cap', () {
      final body = Uint8List.fromList(gzip.encode(Uint8List(2048)));
      expect(gunzipCapped(body, cap: 2048), hasLength(2048));
      expect(
        () => gunzipCapped(body, cap: 2047),
        throwsA(isA<TrackTooLarge>()),
      );
    });
  });
}
