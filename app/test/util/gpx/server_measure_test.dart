import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/gpx/server_measure.dart';

/// A Dio whose every request is answered by [respond]; the request options
/// are recorded so a test can assert what was sent.
({Dio dio, List<RequestOptions> requests}) _fakeDio(
  Future<void> Function(RequestOptions options, RequestInterceptorHandler h)
  respond,
) {
  final requests = <RequestOptions>[];
  final dio = Dio(BaseOptions(baseUrl: 'https://test.local/api/v1'));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) async {
        requests.add(options);
        await respond(options, handler);
      },
    ),
  );
  return (dio: dio, requests: requests);
}

Future<void> Function(RequestOptions, RequestInterceptorHandler) _status(
  int status,
  dynamic data,
) {
  return (options, handler) async {
    final response = Response(
      requestOptions: options,
      statusCode: status,
      data: data,
    );
    if (status >= 400) {
      handler.reject(
        DioException(
          requestOptions: options,
          response: response,
          type: DioExceptionType.badResponse,
        ),
      );
    } else {
      handler.resolve(response);
    }
  };
}

Trail _trail({
  String name = 'Dart name',
  DateTime? date,
  double distance = 100,
}) {
  final now = DateTime.utc(2024, 1, 1);
  return Trail(
    id: 'x',
    name: name,
    date: date,
    distance: distance,
    elevationGain: 5,
    elevationLoss: 6,
    duration: 7,
    lat: 1,
    lon: 2,
    minLat: 1,
    maxLat: 2,
    minLon: 3,
    maxLon: 4,
    created: now,
    updated: now,
  );
}

const _measurementJson = <String, dynamic>{
  'name': 'Server name',
  'date': '2024-05-01',
  'lat': 47.0,
  'lon': 9.0,
  'distance': 4321,
  'duration': 600,
  'elevation_gain': 210,
  'elevation_loss': 190.5,
  'min_lat': 46.9,
  'max_lat': 47.1,
  'min_lon': 8.9,
  'max_lon': 9.1,
  'point_count': 12,
  'elevation_source': 'dem',
};

void main() {
  group('ServerMeasurement.fromJson', () {
    test('reads the snake_case keys and turns ints into doubles', () {
      final m = ServerMeasurement.fromJson(_measurementJson);
      expect(m.distance, 4321.0);
      expect(m.duration, 600.0);
      expect(m.elevationGain, 210.0);
      expect(m.elevationLoss, 190.5);
      expect(m.minLat, 46.9);
      expect(m.maxLat, 47.1);
      expect(m.minLon, 8.9);
      expect(m.maxLon, 9.1);
      expect(m.lat, 47.0);
      expect(m.lon, 9.0);
      expect(m.name, 'Server name');
      expect(m.date, DateTime.parse('2024-05-01'));
      expect(m.pointCount, 12);
      expect(m.elevationSource, 'dem');
    });

    test('a non-number or non-finite value becomes 0', () {
      final m = ServerMeasurement.fromJson({
        'distance': 'far',
        'duration': double.nan,
        'elevation_gain': double.infinity,
        'elevation_loss': null,
        'point_count': 'many',
      });
      expect(m.distance, 0);
      expect(m.duration, 0);
      expect(m.elevationGain, 0);
      expect(m.elevationLoss, 0);
      expect(m.pointCount, 0);
    });

    test(
      'an empty or unparseable date is null and a missing name is empty',
      () {
        expect(ServerMeasurement.fromJson({'date': ''}).date, isNull);
        expect(ServerMeasurement.fromJson({'date': 'not a date'}).date, isNull);
        expect(ServerMeasurement.fromJson({'date': 5}).date, isNull);
        expect(ServerMeasurement.fromJson(const {}).name, '');
      },
    );
  });

  group('measureGpxOnServer', () {
    test('posts the GPX text with the collection and file name', () async {
      final fake = _fakeDio(_status(200, _measurementJson));

      final m = await measureGpxOnServer(
        fake.dio,
        '<gpx/>',
        filename: 'track.gpx',
      );

      expect(m, isNotNull);
      expect(m!.distance, 4321.0);
      final request = fake.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/gpx/measure');
      expect(request.data, '<gpx/>');
      expect(request.contentType, 'application/gpx+xml');
      expect(request.queryParameters, {
        'collection': 'trails',
        'filename': 'track.gpx',
      });
    });

    test('a 200 whose body is not a JSON object throws FormatException', () {
      final fake = _fakeDio(_status(200, '<html></html>'));
      expect(
        measureGpxOnServer(fake.dio, '<gpx/>'),
        throwsA(isA<FormatException>()),
      );
    });

    test('a 404 returns null so the caller keeps the device numbers', () async {
      final fake = _fakeDio(_status(404, {'message': 'not found'}));
      expect(await measureGpxOnServer(fake.dio, '<gpx/>'), isNull);
    });

    test('a 400 with a validation_gpx code throws GpxMeasureException', () {
      final fake = _fakeDio(
        _status(400, {
          'status': 400,
          'data': {
            'gpx': {'code': 'validation_gpx_malformed', 'message': 'x'},
          },
        }),
      );
      expect(
        measureGpxOnServer(fake.dio, '<gpx/>'),
        throwsA(
          isA<GpxMeasureException>().having(
            (e) => e.code,
            'code',
            'validation_gpx_malformed',
          ),
        ),
      );
    });

    test('a 400 without such a code rethrows the DioException', () {
      final fake = _fakeDio(_status(400, {'message': 'bad'}));
      expect(
        measureGpxOnServer(fake.dio, '<gpx/>'),
        throwsA(isA<DioException>()),
      );
    });

    test('a 500 and a 503 rethrow the DioException', () async {
      for (final status in [500, 503]) {
        final fake = _fakeDio(_status(status, {'message': 'server_busy'}));
        await expectLater(
          measureGpxOnServer(fake.dio, '<gpx/>'),
          throwsA(isA<DioException>()),
        );
      }
    });

    test('a connection error rethrows the DioException', () {
      final fake = _fakeDio((options, handler) async {
        handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ),
        );
      });
      expect(
        measureGpxOnServer(fake.dio, '<gpx/>'),
        throwsA(isA<DioException>()),
      );
    });
  });

  group('measureGpxOnServerBestEffort', () {
    test('a 200 returns the measurement and posts the GPX text', () async {
      final fake = _fakeDio(_status(200, _measurementJson));

      final m = await measureGpxOnServerBestEffort(
        fake.dio,
        '<gpx/>',
        filename: 'track.gpx',
      );

      expect(m, isNotNull);
      expect(m!.distance, 4321.0);
      final request = fake.requests.single;
      expect(request.method, 'POST');
      expect(request.path, '/gpx/measure');
      expect(request.data, '<gpx/>');
      expect(request.queryParameters, {
        'collection': 'trails',
        'filename': 'track.gpx',
      });
    });

    test('a 404 returns null', () async {
      final fake = _fakeDio(_status(404, {'message': 'not found'}));
      expect(await measureGpxOnServerBestEffort(fake.dio, '<gpx/>'), isNull);
    });

    test('a 400 with a validation_gpx code still throws', () {
      final fake = _fakeDio(
        _status(400, {
          'status': 400,
          'data': {
            'gpx': {'code': 'validation_gpx_malformed', 'message': 'x'},
          },
        }),
      );
      expect(
        measureGpxOnServerBestEffort(fake.dio, '<gpx/>'),
        throwsA(
          isA<GpxMeasureException>().having(
            (e) => e.code,
            'code',
            'validation_gpx_malformed',
          ),
        ),
      );
    });

    final fallbacks =
        <
          String,
          Future<void> Function(RequestOptions, RequestInterceptorHandler)
        >{
          'a 400 without a validation code': (o, h) =>
              _status(400, {'message': 'bad'})(o, h),
          'a 500': (o, h) => _status(500, {'message': 'oops'})(o, h),
          'a 503 server_busy': (o, h) =>
              _status(503, {'message': 'server_busy'})(o, h),
          'a connection error': (o, h) async => h.reject(
            DioException(
              requestOptions: o,
              type: DioExceptionType.connectionError,
            ),
          ),
          'a receive timeout': (o, h) async => h.reject(
            DioException(
              requestOptions: o,
              type: DioExceptionType.receiveTimeout,
            ),
          ),
          'a 200 whose body is not a JSON object': (o, h) =>
              _status(200, '<html></html>')(o, h),
        };
    for (final entry in fallbacks.entries) {
      test('${entry.key} returns null without throwing', () async {
        final fake = _fakeDio(entry.value);
        expect(await measureGpxOnServerBestEffort(fake.dio, '<gpx/>'), isNull);
      });
    }
  });

  group('gpxErrorCode', () {
    DioException dioError(dynamic body) {
      final options = RequestOptions(path: '/gpx/measure');
      return DioException(
        requestOptions: options,
        response: Response(
          requestOptions: options,
          statusCode: 400,
          data: body,
        ),
      );
    }

    test('reads data.gpx.code', () {
      expect(
        gpxErrorCode(
          dioError({
            'data': {
              'gpx': {'code': 'validation_gpx_truncated'},
            },
          }),
        ),
        'validation_gpx_truncated',
      );
    });

    test('reads detail.data.gpx.code', () {
      expect(
        gpxErrorCode(
          dioError({
            'detail': {
              'data': {
                'gpx': {'code': 'validation_gpx_too_large'},
              },
            },
          }),
        ),
        'validation_gpx_too_large',
      );
    });

    test('reads the code of a GpxMeasureException', () {
      expect(
        gpxErrorCode(const GpxMeasureException('validation_gpx_too_complex')),
        'validation_gpx_too_complex',
      );
    });

    test('is null for other codes, odd shapes and other errors', () {
      expect(
        gpxErrorCode(
          dioError({
            'data': {
              'gpx': {'code': 'validation_required'},
            },
          }),
        ),
        isNull,
      );
      expect(gpxErrorCode(dioError('plain text')), isNull);
      expect(gpxErrorCode(dioError({'data': 5, 'detail': []})), isNull);
      expect(
        gpxErrorCode(
          dioError({
            'data': {'gpx': 'x'},
          }),
        ),
        isNull,
      );
      expect(gpxErrorCode(const FormatException('x')), isNull);
      expect(gpxErrorCode(StateError('x')), isNull);
    });
  });

  group('gpxErrorMessage', () {
    final l10n = lookupAppLocalizations(const Locale('en'));

    DioException dioError(int status, dynamic body) {
      final options = RequestOptions(path: '/gpx/measure');
      return DioException(
        requestOptions: options,
        response: Response(
          requestOptions: options,
          statusCode: status,
          data: body,
        ),
      );
    }

    test('maps each GpxMeasureException code to its message', () {
      expect(
        gpxErrorMessage(
          l10n,
          const GpxMeasureException('validation_gpx_truncated'),
        ),
        l10n.gpx_error_truncated,
      );
      expect(
        gpxErrorMessage(
          l10n,
          const GpxMeasureException('validation_gpx_malformed'),
        ),
        l10n.gpx_error_malformed,
      );
      expect(
        gpxErrorMessage(
          l10n,
          const GpxMeasureException('validation_gpx_too_large'),
        ),
        l10n.gpx_error_too_large,
      );
      expect(
        gpxErrorMessage(
          l10n,
          const GpxMeasureException('validation_gpx_too_complex'),
        ),
        l10n.gpx_error_too_complex,
      );
    });

    test('maps a DioException carrying detail.data.gpx.code', () {
      final error = dioError(400, {
        'detail': {
          'data': {
            'gpx': {'code': 'validation_gpx_too_large'},
          },
        },
      });
      expect(gpxErrorMessage(l10n, error), l10n.gpx_error_too_large);
    });

    test('is null for an unknown code, a 500, a FormatException and a '
        'StateError', () {
      expect(
        gpxErrorMessage(
          l10n,
          const GpxMeasureException('validation_gpx_other'),
        ),
        isNull,
      );
      expect(gpxErrorMessage(l10n, dioError(500, {'message': 'boom'})), isNull);
      expect(gpxErrorMessage(l10n, const FormatException('x')), isNull);
      expect(gpxErrorMessage(l10n, StateError('x')), isNull);
    });
  });

  group('applyServerMeasurement', () {
    final measurement = ServerMeasurement.fromJson(_measurementJson);

    test('overlays the numbers and the start point', () {
      final out = applyServerMeasurement(_trail(), measurement);
      expect(out.distance, 4321.0);
      expect(out.duration, 600.0);
      expect(out.elevationGain, 210.0);
      expect(out.elevationLoss, 190.5);
      expect(out.minLat, 46.9);
      expect(out.maxLat, 47.1);
      expect(out.minLon, 8.9);
      expect(out.maxLon, 9.1);
      expect(out.lat, 47.0);
      expect(out.lon, 9.0);
    });

    test('keeps a Dart name and date', () {
      final date = DateTime.utc(2020, 2, 2);
      final out = applyServerMeasurement(
        _trail(name: 'Dart name', date: date),
        measurement,
      );
      expect(out.name, 'Dart name');
      expect(out.date, date);
    });

    test('fills an empty name and a missing date from the server', () {
      final out = applyServerMeasurement(_trail(name: ''), measurement);
      expect(out.name, 'Server name');
      expect(out.date, DateTime.parse('2024-05-01'));
    });

    test('returns the trail unchanged when the server saw no points', () {
      final trail = _trail();
      final out = applyServerMeasurement(
        trail,
        ServerMeasurement.fromJson(const {'distance': 9, 'point_count': 0}),
      );
      expect(out, trail);
    });
  });
}
