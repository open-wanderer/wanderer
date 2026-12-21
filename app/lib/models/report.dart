import 'package:dio/dio.dart';

/// Length the server accepts for a report's comment, in UTF-16 code units.
const kMaxReportCommentLength = 1000;

enum ReportKind {
  trail('trail'),
  list('list'),
  summitLog('summit_log'),
  comment('comment'),
  actor('actor');

  const ReportKind(this.apiValue);

  final String apiValue;
}

enum ReportCategory {
  spam('spam'),
  illegal('illegal'),
  harassment('harassment'),
  sexual('sexual'),
  other('other');

  const ReportCategory(this.apiValue);

  final String apiValue;
}

/// An image that passed the content check, ready to be attached.
class ReportImage {
  const ReportImage({
    required this.path,
    required this.name,
    required this.mediaType,
  });

  final String path;
  final String name;
  final DioMediaType mediaType;
}

class ReportInput {
  const ReportInput({
    required this.kind,
    required this.id,
    required this.category,
    required this.comment,
    this.image,
    this.forward = false,
  });

  final ReportKind kind;
  final String id;
  final ReportCategory category;
  final String comment;
  final ReportImage? image;

  /// Sent only when true, because the server treats a missing field as "no".
  final bool forward;
}

/// Why a report was refused. The form turns each value into a message.
enum ReportFailure {
  duplicate,
  rateLimited,
  unavailable,
  ownContent,
  imageType,
  imageSize,
  commentLong,
  commentRequired,
  generic,
}

class ReportException implements Exception {
  const ReportException(this.failure);

  final ReportFailure failure;

  @override
  String toString() => 'ReportException(${failure.name})';
}
