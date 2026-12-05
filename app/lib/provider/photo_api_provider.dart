import 'package:dio/dio.dart';

/// Explicit compatibility for waypoint creates by the older offline queue.
/// The normal editor and standalone photo journal do not select a transport.
enum PhotoApiMode { legacy, assets }

/// Allows a legacy queue caller to hand rejected files to the Asset journal.
bool isLegacyPhotoFieldRemoved(Object error) {
  if (error is! DioException || error.response?.statusCode != 400) return false;
  final body = error.response?.data;
  return body is Map &&
      body['message'] is String &&
      (body['message'] as String).endsWith('_photos_form_field_removed');
}
