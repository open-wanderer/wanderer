import 'package:dio/dio.dart';
import 'package:wanderer/models/trail.dart';

/// Codes the server refuses a save with when only its `elevation_source` step
/// failed. The record was not written.
const _elevationSaveCodes = {
  'remote_record',
  'no_gpx',
  'gpx_unusable',
  'no_file_heights',
  'no_terrain_data',
  'correction_in_progress',
  'terrain_failed',
  'terrain_unavailable',
  'server_busy',
  'gpx_changed',
  'record_changed',
};

/// The code a save that sent `elevation_source` was refused with, or null for
/// any other failure. Never throws on an odd body shape.
String? elevationSaveRefusal(Object error) {
  if (error is! DioException) return null;
  final body = error.response?.data;
  if (body is! Map) return null;
  final message = body['message'];
  return message is String && _elevationSaveCodes.contains(message)
      ? message
      : null;
}

/// Sends the multipart body [build] makes for [trail] through [send]. When the
/// server refuses only the staged elevation source, the trail is sent once
/// more without it, so the rest of the edit still lands; `elevationRefused`
/// reports that. A multipart body can be sent only once, hence [build].
Future<({Response<dynamic> response, bool elevationRefused})>
sendWithElevationFallback(
  Trail trail, {
  required Future<FormData> Function(Trail trail) build,
  required Future<Response<dynamic>> Function(FormData data) send,
}) async {
  try {
    return (response: await send(await build(trail)), elevationRefused: false);
  } catch (e) {
    if (trail.stagedElevationSource == null ||
        elevationSaveRefusal(e) == null) {
      rethrow;
    }
  }
  final withoutSource = trail.copyWith(stagedElevationSource: null);
  return (
    response: await send(await build(withoutSource)),
    elevationRefused: true,
  );
}
