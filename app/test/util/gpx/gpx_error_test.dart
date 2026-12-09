import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/util/gpx/gpx_error.dart';

DioException _dioError(dynamic body, {int status = 400}) {
  final options = RequestOptions(path: '/trail/form');
  return DioException(
    requestOptions: options,
    response: Response(requestOptions: options, statusCode: status, data: body),
  );
}

void main() {
  group('gpxErrorCode', () {
    test('reads data.gpx.code', () {
      expect(
        gpxErrorCode(
          _dioError({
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
          _dioError({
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

    test('is null for other codes, odd shapes and other errors', () {
      expect(
        gpxErrorCode(
          _dioError({
            'data': {
              'gpx': {'code': 'validation_required'},
            },
          }),
        ),
        isNull,
      );
      expect(gpxErrorCode(_dioError('plain text')), isNull);
      expect(gpxErrorCode(_dioError({'data': 5, 'detail': []})), isNull);
      expect(
        gpxErrorCode(
          _dioError({
            'data': {'gpx': 'x'},
          }),
        ),
        isNull,
      );
      expect(gpxErrorCode(const FormatException('x')), isNull);
      expect(gpxErrorCode(StateError('x')), isNull);
    });
  });

  group('gpxCodeMessage', () {
    final l10n = lookupAppLocalizations(const Locale('en'));

    test('maps each validation_gpx code to its message', () {
      expect(
        gpxCodeMessage(l10n, 'validation_gpx_truncated'),
        l10n.gpx_error_truncated,
      );
      expect(
        gpxCodeMessage(l10n, 'validation_gpx_malformed'),
        l10n.gpx_error_malformed,
      );
      expect(
        gpxCodeMessage(l10n, 'validation_gpx_too_large'),
        l10n.gpx_error_too_large,
      );
      expect(
        gpxCodeMessage(l10n, 'validation_gpx_too_complex'),
        l10n.gpx_error_too_complex,
      );
    });

    test('is null for an unknown code and for null', () {
      expect(gpxCodeMessage(l10n, 'validation_gpx_other'), isNull);
      expect(gpxCodeMessage(l10n, null), isNull);
    });
  });

  group('gpxErrorMessage', () {
    final l10n = lookupAppLocalizations(const Locale('en'));

    test('maps a DioException carrying detail.data.gpx.code', () {
      final error = _dioError({
        'detail': {
          'data': {
            'gpx': {'code': 'validation_gpx_too_large'},
          },
        },
      });
      expect(gpxErrorMessage(l10n, error), l10n.gpx_error_too_large);
    });

    test('is null for a 500, a FormatException and a StateError', () {
      expect(
        gpxErrorMessage(l10n, _dioError({'message': 'boom'}, status: 500)),
        isNull,
      );
      expect(gpxErrorMessage(l10n, const FormatException('x')), isNull);
      expect(gpxErrorMessage(l10n, StateError('x')), isNull);
    });
  });
}
