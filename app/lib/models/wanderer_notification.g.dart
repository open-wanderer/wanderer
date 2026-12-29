// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'wanderer_notification.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_NotificationExpand _$NotificationExpandFromJson(Map<String, dynamic> json) =>
    _NotificationExpand(
      author: json['author'] == null
          ? null
          : Actor.fromJson(json['author'] as Map<String, dynamic>),
    );

Map<String, dynamic> _$NotificationExpandToJson(_NotificationExpand instance) =>
    <String, dynamic>{'author': instance.author};

_WandererNotification _$WandererNotificationFromJson(
  Map<String, dynamic> json,
) => _WandererNotification(
  id: json['id'] as String,
  type: $enumDecode(
    _$NotificationTypeEnumMap,
    json['type'],
    unknownValue: NotificationType.unknown,
  ),
  metadata: json['metadata'] as Map<String, dynamic>?,
  seen: json['seen'] as bool? ?? false,
  created: DateTime.parse(json['created'] as String),
  expand: json['expand'] == null
      ? null
      : NotificationExpand.fromJson(json['expand'] as Map<String, dynamic>),
);

Map<String, dynamic> _$WandererNotificationToJson(
  _WandererNotification instance,
) => <String, dynamic>{
  'id': instance.id,
  'type': _$NotificationTypeEnumMap[instance.type]!,
  'metadata': instance.metadata,
  'seen': instance.seen,
  'created': instance.created.toIso8601String(),
  'expand': instance.expand,
};

const _$NotificationTypeEnumMap = {
  NotificationType.trailShare: 'trail_share',
  NotificationType.listShare: 'list_share',
  NotificationType.newFollower: 'new_follower',
  NotificationType.trailComment: 'trail_comment',
  NotificationType.trailLike: 'trail_like',
  NotificationType.summitLogCreate: 'summit_log_create',
  NotificationType.commentMention: 'comment_mention',
  NotificationType.trailMention: 'trail_mention',
  NotificationType.summitLogMention: 'summit_log_mention',
  NotificationType.unknown: 'unknown',
};
