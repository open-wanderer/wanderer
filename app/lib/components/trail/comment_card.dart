import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/moderation/content_actions_menu.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/comment.dart';
import 'package:wanderer/models/report.dart';
import 'package:timeago/timeago.dart' as timeago;
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/moderation/author_label.dart';

class CommentCard extends ConsumerWidget {
  final Comment comment;

  /// Whether a successful block shows a toast.
  final bool toastOnBlocked;

  /// Called after the author of the comment was blocked from its menu.
  final VoidCallback? onAuthorBlocked;

  /// Focus node of the menu trigger, so the list can move focus to it.
  final FocusNode? menuFocusNode;

  const CommentCard({
    super.key,
    required this.comment,
    this.toastOnBlocked = true,
    this.onAuthorBlocked,
    this.menuFocusNode,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final author = comment.expand?.author;
    final ownActorId = ref.watch(authProvider.select((a) => a.value?.actorId));
    final hasMenu = hasContentActions(author, ownActorId);
    final labelStyle = Theme.of(context).textTheme.labelSmall;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ActorAvatar.fromActor(actor: author, radius: 16),
        const SizedBox(width: 12),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      children: [
                        if (author != null)
                          Text(authorLabel(author), style: labelStyle),
                        Text(
                          timeago.format(comment.created) +
                              (comment.created != comment.updated
                                  ? " (${l10n.edited})"
                                  : ""),
                          style: labelStyle?.copyWith(
                            color: Theme.of(context).colorScheme.onSurface
                                .withValues(alpha: 0.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (hasMenu)
                    ContentActionsMenu(
                      author: author!,
                      reportTarget: ReportTarget.comment(comment),
                      viewerBlock: comment.viewerBlock,
                      card: true,
                      toastOnBlocked: toastOnBlocked,
                      triggerFocusNode: menuFocusNode,
                      triggerLabel: l10n.comment_actions_label(
                        actorHandle(author.preferredUsername, author.domain),
                      ),
                      onBlocked: onAuthorBlocked == null
                          ? null
                          : (_) => onAuthorBlocked!(),
                    ),
                ],
              ),
              if (!hasMenu) const SizedBox(height: 4),
              Html(
                data: comment.text,
                style: {
                  "body": Style(
                    padding: HtmlPaddings.zero,
                    margin: Margins.zero,
                  ),
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}
