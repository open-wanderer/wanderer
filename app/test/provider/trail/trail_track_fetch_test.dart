import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';

const _gpxText = '''<?xml version="1.0" encoding="UTF-8"?>
<gpx version="1.1" creator="test" xmlns="http://www.topografix.com/GPX/1/1">
  <trk><trkseg>
    <trkpt lat="47.0" lon="11.0"><ele>500</ele></trkpt>
    <trkpt lat="47.001" lon="11.001"><ele>510</ele></trkpt>
  </trkseg></trk>
</gpx>''';

Map<String, dynamic> _record({String? gpx = 'a.gpx'}) => {
  'id': 'x',
  'name': 'Test trail',
  'gpx': gpx,
  'created': '2024-05-01 08:00:00.000Z',
  'updated': '2024-05-01 08:00:00.000Z',
};

Uint8List _trackBytes({String marker = 'dem'}) => Uint8List.fromList(
  gzip.encode(
    utf8.encode(
      jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'geometry': {
              'type': 'LineString',
              'coordinates': [
                [11.0, 47.0, 500],
                [11.001, 47.001, 510],
              ],
            },
            'properties': {},
          },
        ],
        'bbox': [11.0, 47.0, 11.001, 47.001],
        'wanderer': {'v': 1, 'elevation': marker},
      }),
    ),
  ),
);

/// Answers the three trail endpoints and counts the requests per path.
class _StubAdapter implements HttpClientAdapter {
  _StubAdapter({
    this.record,
    this.trackStatus = 200,
    this.gpxStatus = 200,
    this.cancelOnTrack,
    Uint8List? track,
  }) : track = track ?? _trackBytes();

  /// Cancelled while the track request is in flight, the way signing out
  /// cancels the session's requests.
  final CancelToken? cancelOnTrack;

  final Map<String, dynamic>? record;
  final int trackStatus;
  final int gpxStatus;
  final Uint8List track;
  final Map<String, int> requests = {};

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    requests[path] = (requests[path] ?? 0) + 1;

    if (path == '/trail/x') {
      return ResponseBody.fromString(
        jsonEncode(record ?? _record()),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
    }
    if (path == '/trail/x/track') {
      if (cancelOnTrack != null) {
        cancelOnTrack!.cancel('Signed out');
        await cancelFuture;
      }
      if (trackStatus != 200) {
        return ResponseBody.fromString('{}', trackStatus);
      }
      return ResponseBody.fromBytes(
        track,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/gzip'],
        },
      );
    }
    if (path == '/files/trails/x/a.gpx') {
      if (gpxStatus != 200) {
        return ResponseBody.fromString('{}', gpxStatus);
      }
      return ResponseBody.fromString(
        _gpxText,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/gpx+xml'],
        },
      );
    }
    return ResponseBody.fromString('{}', 404);
  }

  @override
  void close({bool force = false}) {}
}

Dio _dio(_StubAdapter adapter) =>
    Dio(BaseOptions(baseUrl: 'https://example.test'))
      ..httpClientAdapter = adapter;

void main() {
  group('fetchDisplayTrail', () {
    test(
      'a trail not on the device draws from the track, not the GPX',
      () async {
        final adapter = _StubAdapter();

        final trail = await fetchDisplayTrail(
          _dio(adapter),
          'x',
          onDevice: false,
        );

        expect(adapter.requests['/trail/x'], 1);
        expect(adapter.requests['/trail/x/track'], 1);
        expect(adapter.requests.containsKey('/files/trails/x/a.gpx'), isFalse);

        final points = trail.expand!.gpx!.trks.single.trksegs.single.trkpts;
        expect(points, hasLength(2));
        expect(points.first.lat, 47.0);
        expect(points.last.ele, 510);
        expect(trail.expand!.gpxData, isNull);
        expect(trail.expand!.elevationSource, 'dem');
      },
    );

    void expectGpxFallback(Trail trail, _StubAdapter adapter) {
      expect(adapter.requests['/trail/x'], 1);
      expect(adapter.requests['/trail/x/track'], 1);
      expect(adapter.requests['/files/trails/x/a.gpx'], 1);

      final points = trail.expand!.gpx!.trks.single.trksegs.single.trkpts;
      expect(points, hasLength(2));
      expect(points.first.lat, 47.0);
      expect(trail.expand!.gpxData, _gpxText);
      expect(trail.expand!.elevationSource, isNull);
    }

    test('a cancelled track request throws and loads no GPX', () async {
      final session = CancelToken();
      final adapter = _StubAdapter(cancelOnTrack: session);
      final dio = _dio(adapter)
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              options.cancelToken ??= session;
              handler.next(options);
            },
          ),
        );

      await expectLater(
        fetchDisplayTrail(dio, 'x', onDevice: false),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      expect(adapter.requests['/trail/x/track'], 1);
      expect(adapter.requests.containsKey('/files/trails/x/a.gpx'), isFalse);
    });

    test('a 404 for the track falls back to the GPX', () async {
      final adapter = _StubAdapter(trackStatus: 404);

      final trail = await fetchDisplayTrail(
        _dio(adapter),
        'x',
        onDevice: false,
      );

      expectGpxFallback(trail, adapter);
    });

    test('any other track failure falls back to the GPX', () async {
      final adapter = _StubAdapter(trackStatus: 500);

      final trail = await fetchDisplayTrail(
        _dio(adapter),
        'x',
        onDevice: false,
      );

      expectGpxFallback(trail, adapter);
    });

    test('a malformed track falls back to the GPX', () async {
      final adapter = _StubAdapter(
        track: Uint8List.fromList(utf8.encode('not gzip')),
      );

      final trail = await fetchDisplayTrail(
        _dio(adapter),
        'x',
        onDevice: false,
      );

      expectGpxFallback(trail, adapter);
    });

    test('a failing track and a failing GPX still show the trail', () async {
      final adapter = _StubAdapter(trackStatus: 404, gpxStatus: 500);

      final trail = await fetchDisplayTrail(
        _dio(adapter),
        'x',
        onDevice: false,
      );

      expect(trail.id, 'x');
      expect(trail.expand?.gpx, isNull);
      expect(trail.expand?.gpxData, isNull);
      expect(adapter.requests['/trail/x'], 1);
    });

    test('a trail without a gpx file requests no track', () async {
      final adapter = _StubAdapter(record: _record(gpx: null));

      final trail = await fetchDisplayTrail(
        _dio(adapter),
        'x',
        onDevice: false,
      );

      expect(adapter.requests.containsKey('/trail/x/track'), isFalse);
      expect(trail.expand?.gpx, isNull);
    });

    test('a failing record request throws', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.test'))
        ..httpClientAdapter = _StubAdapter(record: null);
      // /trail/y is not served by the stub: 404 on the record itself.
      await expectLater(
        fetchDisplayTrail(dio, 'y', onDevice: false),
        throwsA(isA<DioException>()),
      );
    });

    test(
      'a trail on the device keeps the GPX path and requests no track',
      () async {
        final adapter = _StubAdapter();

        final trail = await fetchDisplayTrail(
          _dio(adapter),
          'x',
          onDevice: true,
        );

        expect(adapter.requests['/files/trails/x/a.gpx'], 1);
        expect(adapter.requests.containsKey('/trail/x/track'), isFalse);
        expect(trail.expand!.gpxData, _gpxText);
        expect(trail.expand!.elevationSource, isNull);
        expect(trail.expand!.gpx, isNotNull);
      },
    );
  });
  group('trailWithGpxForDownload', () {
    Trail trackOpened() => Trail.fromJson(_record());

    test('returns the same trail and requests nothing when gpxData is set',
        () async {
      final adapter = _StubAdapter();
      final trail = trackOpened().copyWith(
        expand: const TrailExpand(gpxData: _gpxText),
      );

      final result = await trailWithGpxForDownload(_dio(adapter), trail);

      expect(identical(result, trail), isTrue);
      expect(adapter.requests, isEmpty);
    });

    test('returns the same trail and requests nothing without a gpx file',
        () async {
      final adapter = _StubAdapter();
      final trail = Trail.fromJson(_record(gpx: null));

      final result = await trailWithGpxForDownload(_dio(adapter), trail);

      expect(identical(result, trail), isTrue);
      expect(adapter.requests, isEmpty);
    });

    test('fetches the record and the GPX when the trail has none', () async {
      final adapter = _StubAdapter();

      final result = await trailWithGpxForDownload(
        _dio(adapter),
        trackOpened(),
      );

      expect(adapter.requests['/trail/x'], 1);
      expect(adapter.requests['/files/trails/x/a.gpx'], 1);
      expect(adapter.requests.containsKey('/trail/x/track'), isFalse);
      expect(result.expand!.gpxData, _gpxText);
      expect(result.expand!.gpx, isNotNull);
      expect(result.expand!.elevationSource, isNull);
    });

    test('throws when a request fails', () async {
      final adapter = _StubAdapter();
      final trail = Trail.fromJson({..._record(), 'id': 'gone'});

      await expectLater(
        trailWithGpxForDownload(_dio(adapter), trail),
        throwsA(isA<DioException>()),
      );
    });
  });
}
