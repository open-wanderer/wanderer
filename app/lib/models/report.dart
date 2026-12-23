import 'package:dio/dio.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/comment.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/util/format.dart';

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

/// What a report is about, as the report screen needs it. Built for content
/// that has a server id and an author record; otherwise there is no target and
/// nothing to report.
class ReportTarget {
  const ReportTarget._({
    required this.kind,
    required this.id,
    required this.title,
    required this.author,
    this.isInstance = false,
    this.authorBlocked = false,
  });

  final ReportKind kind;
  final String id;

  /// What the box on the form names: the name of a trail or list, the text of
  /// a comment, the date of a summit log or the name of a profile.
  final String title;

  /// Whoever wrote the content, or the profile that is reported.
  final Actor author;

  /// Whether [author] is a server's own actor rather than a person, which has
  /// no profile to report.
  final bool isInstance;

  /// Whether the signed-in user already blocks [author], as the record the
  /// report was opened from says. The sent stage offers to block only when not.
  final bool authorBlocked;

  /// This target with [authorBlocked] as the record of the menu that opens the
  /// report names it.
  ReportTarget withAuthorBlocked(bool blocked) => ReportTarget._(
    kind: kind,
    id: id,
    title: title,
    author: author,
    isInstance: isInstance,
    authorBlocked: blocked,
  );

  static ReportTarget? trail(Trail trail) {
    final author = trail.expand?.author;
    if (author == null || trail.id.isEmpty) return null;
    return ReportTarget._(
      kind: ReportKind.trail,
      id: trail.id,
      title: trail.name,
      author: author,
    );
  }

  static ReportTarget? list(WandererList list) {
    final author = list.expand?.author;
    if (author == null || list.id.isEmpty) return null;
    return ReportTarget._(
      kind: ReportKind.list,
      id: list.id,
      title: list.name,
      author: author,
    );
  }

  static ReportTarget? comment(Comment comment) {
    final author = comment.expand?.author;
    if (author == null || comment.id.isEmpty) return null;
    final preview = formatHtmlAsTextPreview(comment.text, _kCommentPreview);
    return ReportTarget._(
      kind: ReportKind.comment,
      id: comment.id,
      title: preview.truncated ? '${preview.text}\u2026' : preview.text,
      author: author,
    );
  }

  static ReportTarget? profile(Actor actor) {
    if (actor.id.isEmpty) return null;
    return ReportTarget._(
      kind: ReportKind.actor,
      id: actor.id,
      title: actor.username.isEmpty ? actor.preferredUsername : actor.username,
      author: actor,
      isInstance: actor.actorType == 'instance',
    );
  }

  /// [dateLabel] is the summit's date as the viewer reads it.
  static ReportTarget? summitLog(SummitLog log, String dateLabel) {
    final author = log.expand?.author;
    if (author == null || log.id.isEmpty) return null;
    return ReportTarget._(
      kind: ReportKind.summitLog,
      id: log.id,
      title: dateLabel,
      author: author,
    );
  }
}

const _kCommentPreview = 120;
