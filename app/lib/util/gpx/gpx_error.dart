import 'package:dio/dio.dart';
import 'package:wanderer/i18n/app_localizations.dart';

const _gpxCodePrefix = 'validation_gpx_';

/// The `validation_gpx_*` code the server refused a GPX file with, or null.
///
/// Reads a [DioException] whose response body has the code at `data.gpx.code`
/// or `detail.data.gpx.code` (the SvelteKit error shape and PocketBase's own).
/// Never throws on an odd body shape.
String? gpxErrorCode(Object error) {
  if (error is! DioException) return null;
  final body = error.response?.data;
  if (body is! Map) return null;
  final code = _codeAt(body['data']) ?? _codeAt(body['detail']);
  if (code != null && code.startsWith(_gpxCodePrefix)) return code;
  return null;
}

/// The translated message for a `validation_gpx_*` [code], or null for any
/// other code (callers fall back to their generic message).
String? gpxCodeMessage(AppLocalizations l10n, String? code) {
  return switch (code) {
    'validation_gpx_truncated' => l10n.gpx_error_truncated,
    'validation_gpx_malformed' => l10n.gpx_error_malformed,
    'validation_gpx_too_large' => l10n.gpx_error_too_large,
    'validation_gpx_too_complex' => l10n.gpx_error_too_complex,
    _ => null,
  };
}

/// The translated message for a `validation_gpx_*` rejection in [error], or
/// null when [error] is not one.
String? gpxErrorMessage(AppLocalizations l10n, Object error) =>
    gpxCodeMessage(l10n, gpxErrorCode(error));

String? _codeAt(Object? container) {
  if (container is! Map) return null;
  final nested = container['data'] ?? container;
  if (nested is! Map) return null;
  final gpx = nested['gpx'];
  if (gpx is! Map) return null;
  final code = gpx['code'];
  return code is String ? code : null;
}
