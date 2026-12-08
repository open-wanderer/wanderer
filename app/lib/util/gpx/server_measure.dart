import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';

/// The numbers the server's `POST /gpx/measure` preview reports for a GPX
/// file. They are what a save stores, except gain and loss of a file without
/// elevation: the preview reports 0, and the save corrects them with DEM.
///
/// Decoded tolerantly: a missing, non-number or non-finite value becomes 0 so
/// a malformed response can never put NaN or infinity on a [Trail].
class ServerMeasurement {
  const ServerMeasurement({
    this.distance = 0,
    this.duration = 0,
    this.elevationGain = 0,
    this.elevationLoss = 0,
    this.minLat = 0,
    this.maxLat = 0,
    this.minLon = 0,
    this.maxLon = 0,
    this.lat = 0,
    this.lon = 0,
    this.name = '',
    this.date,
    this.pointCount = 0,
    this.elevationSource = '',
  });

  factory ServerMeasurement.fromJson(Map<String, dynamic> json) {
    final rawDate = json['date'];
    final rawName = json['name'];
    final rawSource = json['elevation_source'];
    return ServerMeasurement(
      distance: _number(json['distance']),
      duration: _number(json['duration']),
      elevationGain: _number(json['elevation_gain']),
      elevationLoss: _number(json['elevation_loss']),
      minLat: _number(json['min_lat']),
      maxLat: _number(json['max_lat']),
      minLon: _number(json['min_lon']),
      maxLon: _number(json['max_lon']),
      lat: _number(json['lat']),
      lon: _number(json['lon']),
      name: rawName is String ? rawName : '',
      date: rawDate is String && rawDate.isNotEmpty
          ? DateTime.tryParse(rawDate)
          : null,
      pointCount: _number(json['point_count']).toInt(),
      elevationSource: rawSource is String ? rawSource : '',
    );
  }

  final double distance;

  /// Seconds.
  final double duration;
  final double elevationGain;
  final double elevationLoss;
  final double minLat;
  final double maxLat;
  final double minLon;
  final double maxLon;
  final double lat;
  final double lon;
  final String name;
  final DateTime? date;
  final int pointCount;
  final String elevationSource;

  static double _number(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    return 0;
  }
}

/// The server rejected the GPX with one of the `validation_gpx_*` codes
/// (truncated, malformed, too large, too complex).
class GpxMeasureException implements Exception {
  const GpxMeasureException(this.code);

  final String code;

  @override
  String toString() => 'GpxMeasureException($code)';
}

const _gpxCodePrefix = 'validation_gpx_';

/// Asks the server to measure [gpxXml] without saving anything.
///
/// Returns null when the server has no such route (404): an older server, so
/// the caller keeps the numbers it measured on the device. Remove the fallback
/// once no supported server lacks the route.
///
/// A 400 carrying a `validation_gpx_*` code throws [GpxMeasureException].
/// Every other failure (5xx, 503 `server_busy`, a timeout, a connection error)
/// is rethrown as the [DioException], and a 200 whose body is not a JSON
/// object throws [FormatException]: only the caller decides what the user sees.
Future<ServerMeasurement?> measureGpxOnServer(
  Dio api,
  String gpxXml, {
  String collection = 'trails',
  String? filename,
}) async {
  final Response<dynamic> response;
  try {
    response = await api.post(
      '/gpx/measure',
      data: gpxXml,
      queryParameters: {'collection': collection, 'filename': ?filename},
      options: Options(
        contentType: 'application/gpx+xml',
        receiveTimeout: const Duration(seconds: 60),
      ),
    );
  } on DioException catch (err) {
    final errorResponse = err.response;
    if (errorResponse == null) rethrow;
    if (errorResponse.statusCode == 404) return null;
    final code = gpxErrorCode(err);
    if (errorResponse.statusCode == 400 && code != null) {
      throw GpxMeasureException(code);
    }
    rethrow;
  }

  final data = response.data;
  if (data is! Map) {
    throw const FormatException('gpx/measure: response is not a JSON object');
  }
  return ServerMeasurement.fromJson(Map<String, dynamic>.from(data));
}

/// Like [measureGpxOnServer], but only a validation refusal
/// ([GpxMeasureException]) reaches the caller. Every other failure returns
/// null, the same as a server without the route: a 400 without a
/// `validation_gpx_*` code, a 5xx or 503 `server_busy`, a timeout, a connection
/// error, or a 200 whose body is not a JSON object. A null lets the caller keep
/// the numbers it measured on the device, and the save measures the file again
/// on the server.
///
/// Only [DioException] and [FormatException] are caught: Dio wraps socket, TLS
/// and timeout failures in the former, so any other error type is a bug and
/// propagates.
Future<ServerMeasurement?> measureGpxOnServerBestEffort(
  Dio api,
  String gpxXml, {
  String collection = 'trails',
  String? filename,
}) async {
  try {
    return await measureGpxOnServer(
      api,
      gpxXml,
      collection: collection,
      filename: filename,
    );
  } on DioException catch (err) {
    debugPrint('gpx/measure preview failed, keeping the device numbers: $err');
    return null;
  } on FormatException catch (err) {
    debugPrint('gpx/measure preview failed, keeping the device numbers: $err');
    return null;
  }
}

/// The `validation_gpx_*` code carried by [error], or null.
///
/// Reads a [GpxMeasureException], or a [DioException] whose response body has
/// the code at `data.gpx.code` or `detail.data.gpx.code` (the SvelteKit error
/// shape and PocketBase's own). Never throws on an odd body shape.
String? gpxErrorCode(Object error) {
  String? code;
  if (error is GpxMeasureException) {
    code = error.code;
  } else if (error is DioException) {
    final body = error.response?.data;
    if (body is Map) {
      code = _codeAt(body['data']) ?? _codeAt(body['detail']);
    }
  }
  if (code != null && code.startsWith(_gpxCodePrefix)) return code;
  return null;
}

/// The translated message for a `validation_gpx_*` rejection in [error], or
/// null when [error] is not one (callers fall back to their generic message).
String? gpxErrorMessage(AppLocalizations l10n, Object error) {
  return switch (gpxErrorCode(error)) {
    'validation_gpx_truncated' => l10n.gpx_error_truncated,
    'validation_gpx_malformed' => l10n.gpx_error_malformed,
    'validation_gpx_too_large' => l10n.gpx_error_too_large,
    'validation_gpx_too_complex' => l10n.gpx_error_too_complex,
    _ => null,
  };
}

String? _codeAt(Object? container) {
  if (container is! Map) return null;
  final nested = container['data'] ?? container;
  if (nested is! Map) return null;
  final gpx = nested['gpx'];
  if (gpx is! Map) return null;
  final code = gpx['code'];
  return code is String ? code : null;
}

/// Overlays the server's numbers on a trail built on the device.
///
/// A non-empty name and a non-null date on [trail] are kept; the server's are
/// used only to fill an empty name or a missing date. A measurement with no
/// points (a degenerate file) leaves [trail] untouched, so a disagreement
/// about an empty file never zeroes the device's numbers.
Trail applyServerMeasurement(Trail trail, ServerMeasurement m) {
  if (m.pointCount <= 0) return trail;
  return trail.copyWith(
    distance: m.distance,
    duration: m.duration,
    elevationGain: m.elevationGain,
    elevationLoss: m.elevationLoss,
    minLat: m.minLat,
    maxLat: m.maxLat,
    minLon: m.minLon,
    maxLon: m.maxLon,
    lat: m.lat,
    lon: m.lon,
    name: trail.name.isEmpty ? m.name : trail.name,
    date: trail.date ?? m.date,
  );
}
