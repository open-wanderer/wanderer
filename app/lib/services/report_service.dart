import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:wanderer/models/report.dart';

const _reportCodes = {
  'report_duplicate': ReportFailure.duplicate,
  'report_rate_limited': ReportFailure.rateLimited,
  'target_unavailable': ReportFailure.unavailable,
  'own_content': ReportFailure.ownContent,
};

const _attachmentCodes = {
  'validation_invalid_mime_type': ReportFailure.imageType,
  'validation_file_size_limit': ReportFailure.imageSize,
};

const _commentCodes = {
  'validation_max_text_constraint': ReportFailure.commentLong,
  'validation_required': ReportFailure.commentRequired,
};

// What the web server answers when it refuses the comment itself.
const _commentIssues = {
  'too_big': ReportFailure.commentLong,
  'too_small': ReportFailure.commentRequired,
  'invalid_type': ReportFailure.commentRequired,
};

/// Sends reports and asks where one can be forwarded. The failures carry codes
/// only; the form chooses the wording.
class ReportService {
  ReportService(this._dio);

  final Dio _dio;

  /// Sends [input]. A request ended through [cancelToken] throws the
  /// cancellation's [DioException]; every other failure is a
  /// [ReportException].
  Future<void> send(ReportInput input, {CancelToken? cancelToken}) async {
    // A form can be read once, so each call builds its own.
    final form = FormData();
    form.fields
      ..add(MapEntry('target_kind', input.kind.apiValue))
      ..add(MapEntry('target_id', input.id))
      ..add(MapEntry('category', input.category.apiValue))
      ..add(MapEntry('comment', input.comment.trim()));
    final image = input.image;
    if (image != null) {
      final MultipartFile file;
      try {
        file = await MultipartFile.fromFile(
          image.path,
          filename: image.name,
          contentType: image.mediaType,
        );
      } on FileSystemException {
        throw const ReportException(ReportFailure.generic);
      }
      form.files.add(MapEntry('attachment', file));
    }
    if (input.forward) form.fields.add(const MapEntry('forward', 'true'));

    try {
      await _dio.put<dynamic>(
        '/report/form',
        data: form,
        cancelToken: cancelToken,
        options: Options(
          sendTimeout: const Duration(minutes: 2),
          receiveTimeout: const Duration(minutes: 1),
        ),
      );
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) rethrow;
      throw ReportException(_failureOf(e.response));
    }
  }

  /// The host a report on this record could also be sent to, or an empty
  /// string when it can't be forwarded or the server can't tell.
  Future<String> forwardHost(
    ReportKind kind,
    String id, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '/report/forward',
        queryParameters: {'kind': kind.apiValue, 'id': id},
        cancelToken: cancelToken,
      );
      final body = _asMap(response.data);
      final host = body?['host'];
      return host is String ? host : '';
    } on DioException {
      return '';
    }
  }
}

ReportFailure _failureOf(Response<dynamic>? response) {
  final status = response?.statusCode;
  if (status == 413) return ReportFailure.imageSize;
  if (status != 400) return ReportFailure.generic;

  final body = _asMap(response?.data);
  final data = _asMap(body?['data']);
  return _lookup(_reportCodes, _asMap(data?['report'])?['code']) ??
      _lookup(_attachmentCodes, _asMap(data?['attachment'])?['code']) ??
      _lookup(_commentCodes, _asMap(data?['comment'])?['code']) ??
      _proxyIssue(body?['detail']) ??
      ReportFailure.generic;
}

ReportFailure? _proxyIssue(Object? detail) {
  if (detail is! List) return null;
  for (final issue in detail) {
    final map = _asMap(issue);
    final path = map?['path'];
    if (path is! List || path.isEmpty || path.first != 'comment') continue;
    final failure = _lookup(_commentIssues, map?['code']);
    if (failure != null) return failure;
  }
  return null;
}

ReportFailure? _lookup(Map<String, ReportFailure> table, Object? code) =>
    code is String ? table[code] : null;

Map<String, dynamic>? _asMap(Object? value) {
  if (value is String) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      return null;
    }
  }
  return value is Map<String, dynamic> ? value : null;
}
