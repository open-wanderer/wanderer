import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:wanderer/models/actor.dart';

part 'wanderer_notification.freezed.dart';
part 'wanderer_notification.g.dart';

@JsonEnum(fieldRename: FieldRename.snake)
enum NotificationType {
  trailShare,
  listShare,
  newFollower,
  trailComment,
  trailLike,
  summitLogCreate,
  commentMention,
  trailMention,
  summitLogMention,

  /// A type a newer server added.
  unknown,
}

@freezed
abstract class NotificationExpand with _$NotificationExpand {
  const factory NotificationExpand({Actor? author}) = _NotificationExpand;

  factory NotificationExpand.fromJson(Map<String, dynamic> json) =>
      _$NotificationExpandFromJson(json);
}

/// Something another user did that concerns the signed-in one.
@freezed
abstract class WandererNotification with _$WandererNotification {
  const WandererNotification._();

  const factory WandererNotification({
    required String id,
    @JsonKey(unknownEnumValue: NotificationType.unknown)
    required NotificationType type,
    Map<String, dynamic>? metadata,
    @Default(false) bool seen,
    required DateTime created,
    NotificationExpand? expand,
  }) = _WandererNotification;

  factory WandererNotification.fromJson(Map<String, dynamic> json) =>
      _$WandererNotificationFromJson(json);

  Actor? get author => expand?.author;

  /// The name of the trail or list it is about.
  String? get subject => _text(switch (type) {
    NotificationType.trailShare => 'trail',
    NotificationType.listShare => 'list',
    _ => 'trail_name',
  });

  /// Where a tap leads, or null when the server did not say. The ids are
  /// those of the records on the user's own server, also for remote authors.
  String? get location {
    switch (type) {
      case NotificationType.newFollower:
        final follower = _text('follower');
        return follower == null ? null : '/profile/$follower';
      case NotificationType.listShare:
        final id = _text('id');
        return id == null ? null : '/list/$id';
      case NotificationType.trailShare:
        final id = _text('id');
        return id == null ? null : '/trail/$id';
      case NotificationType.trailComment || NotificationType.commentMention:
        final id = _text('trail_id');
        return id == null ? null : '/trail/$id?tab=comments';
      case NotificationType.trailLike ||
          NotificationType.summitLogCreate ||
          NotificationType.summitLogMention:
        final id = _text('trail_id');
        return id == null ? null : '/trail/$id';
      case NotificationType.trailMention:
        // The server sends the trail as 'id' here.
        final id = _text('trail_id') ?? _text('id');
        return id == null ? null : '/trail/$id';
      case NotificationType.unknown:
        return null;
    }
  }

  String? _text(String key) {
    final value = metadata?[key];
    return value is String && value.isNotEmpty ? value : null;
  }
}
