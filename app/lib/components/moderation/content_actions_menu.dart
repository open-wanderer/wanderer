import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/actions/block_user.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/util/format.dart';

enum _ContentAction { block, unblock }

/// The "..." menu for content written by someone else. Renders nothing for
/// the signed-in user's own content.
class ContentActionsMenu extends ConsumerWidget {
  /// The author of the content the menu belongs to.
  final Actor author;

  /// Called after a block went through.
  final VoidCallback? onBlocked;

  /// Called after the author was unblocked.
  final VoidCallback? onUnblocked;

  /// Accessible name of the trigger. The built-in menu tooltip is used when
  /// null; lists of identical triggers need one that names the author.
  final String? triggerLabel;

  /// Size of the trigger icon.
  final double iconSize;

  /// Whether a successful block shows a toast. For screens that stay as they
  /// are and give no other sign of the change.
  final bool toastOnBlocked;

  /// Whether the trigger sits on a filled circle, for an app bar that floats
  /// over the content as on the detail screens.
  final bool overContent;

  const ContentActionsMenu({
    super.key,
    required this.author,
    this.onBlocked,
    this.onUnblocked,
    this.triggerLabel,
    this.iconSize = 18,
    this.toastOnBlocked = false,
    this.overContent = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ownActorId = ref.watch(authProvider.select((a) => a.value?.actorId));
    if (ownActorId == null || ownActorId == author.id) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context)!;
    final blocked = ref.watch(
      blockedUsersProvider.select((s) => s.contains(author.id)),
    );

    final colors = Theme.of(context).colorScheme;

    return PopupMenuButton<_ContentAction>(
      tooltip: triggerLabel,
      offset: overContent ? const Offset(0, 48) : Offset.zero,
      style: overContent
          ? IconButton.styleFrom(backgroundColor: colors.surface)
          : null,
      icon: FaIcon(
        FontAwesomeIcons.ellipsisVertical,
        size: iconSize,
        color: overContent
            ? colors.onSurface
            : colors.onSurface.withValues(alpha: 0.6),
      ),
      onSelected: (action) => _onSelected(context, ref, action),
      itemBuilder: (context) => [
        if (blocked)
          PopupMenuItem(
            value: _ContentAction.unblock,
            child: ListTile(
              leading: const FaIcon(FontAwesomeIcons.unlock, size: 18),
              title: Text(l10n.unblock_user),
              contentPadding: EdgeInsets.zero,
            ),
          )
        else
          PopupMenuItem(
            value: _ContentAction.block,
            child: ListTile(
              leading: const FaIcon(FontAwesomeIcons.ban, size: 18),
              title: Text(l10n.block_user),
              contentPadding: EdgeInsets.zero,
            ),
          ),
      ],
    );
  }

  Future<void> _onSelected(
    BuildContext context,
    WidgetRef ref,
    _ContentAction action,
  ) async {
    switch (action) {
      case _ContentAction.block:
        final done = await confirmAndBlockUser(
          context,
          ref,
          author,
          toastOnDone: toastOnBlocked,
        );
        if (done) onBlocked?.call();
      case _ContentAction.unblock:
        final done = await unblockUser(
          context,
          ref,
          actorId: author.id,
          acct: actorHandle(author.preferredUsername, author.domain),
        );
        if (done) onUnblocked?.call();
    }
  }
}
