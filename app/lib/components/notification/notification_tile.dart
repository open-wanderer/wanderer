import 'package:flutter/material.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/wanderer_notification.dart';
import 'package:wanderer/util/relative_time.dart';

class NotificationTile extends StatelessWidget {
  final WandererNotification notification;
  final VoidCallback onTap;

  const NotificationTile({
    super.key,
    required this.notification,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final seen = notification.seen;
    final detail = _detail();

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      onTap: onTap,
      leading: ActorAvatar.fromActor(actor: notification.author, radius: 20),
      title: Text(
        _title(l10n),
        style: TextStyle(
          fontWeight: seen ? FontWeight.normal : FontWeight.w600,
        ),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (detail != null)
            Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(
            formatTimeAgo(
              notification.created,
              Localizations.localeOf(context),
            ),
            style: theme.textTheme.labelSmall?.copyWith(color: Colors.grey),
          ),
        ],
      ),
      trailing: seen
          ? null
          : Semantics(
              label: l10n.notification_unread,
              child: Badge(
                smallSize: 10,
                backgroundColor: theme.colorScheme.onSurface,
              ),
            ),
    );
  }

  String _title(AppLocalizations l10n) {
    final user = notification.author?.username ?? '?';
    final trail = notification.subject ?? '';
    return switch (notification.type) {
      NotificationType.trailShare => l10n.notification_trail_share(user),
      NotificationType.listShare => l10n.notification_list_share(user),
      NotificationType.newFollower => l10n.notification_new_follower,
      NotificationType.trailComment => l10n.notification_trail_comment(
        user,
        trail,
      ),
      NotificationType.trailLike => l10n.notification_trail_like(user, trail),
      NotificationType.summitLogCreate => l10n.notification_summit_log_create(
        user,
        trail,
      ),
      NotificationType.commentMention => l10n.notification_comment_mention(
        user,
      ),
      NotificationType.trailMention => l10n.notification_trail_mention(user),
      NotificationType.summitLogMention => l10n.notification_summit_log_mention(
        user,
      ),
      NotificationType.unknown => l10n.notification_unknown(user),
    };
  }

  /// What the title leaves out.
  String? _detail() => switch (notification.type) {
    NotificationType.newFollower => notification.author?.username,
    NotificationType.trailShare ||
    NotificationType.listShare => notification.subject,
    _ => null,
  };
}
