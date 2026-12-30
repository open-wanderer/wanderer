import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/notification/unread_notifications_provider.dart';

/// Shows the number of unread notifications at the top right of [child], and
/// nothing when there are none or the number is not known.
class UnreadBadge extends ConsumerWidget {
  final Widget child;

  /// Moves the number away from the corner, so that it leaves a small [child]
  /// recognizable.
  final Offset? offset;

  const UnreadBadge({super.key, this.offset, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actorId = ref.watch(authProvider).value?.actorId;
    final count = actorId == null
        ? 0
        : ref.watch(unreadNotificationsProvider(actorId)).value ?? 0;
    final colors = Theme.of(context).colorScheme;
    return Badge.count(
      count: count,
      maxCount: 99,
      isLabelVisible: count > 0,
      offset: offset,
      // As on the web. The theme's error color is too pale to stand out.
      backgroundColor: colors.onSurface,
      textColor: colors.surface,
      child: child,
    );
  }
}
