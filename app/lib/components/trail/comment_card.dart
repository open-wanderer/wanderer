import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:timeago/timeago.dart' as timeago;
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/user_html.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/comment.dart';

enum _CommentAction { edit, delete }

/// The server saves a new comment a second time to store its IRI, so `updated`
/// is slightly later than `created` even when nobody edited the comment.
const _editedTolerance = Duration(seconds: 5);

class CommentCard extends StatelessWidget {
  final Comment comment;

  /// The edit and delete menu is shown only when both callbacks are set.
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const CommentCard({
    super.key,
    required this.comment,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final author = comment.expand?.author;
    final isSkeleton = Skeletonizer.maybeOf(context)?.enabled ?? false;
    final edited =
        comment.updated.difference(comment.created) > _editedTolerance;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Replaced so that no avatar is fetched for the mock author.
        Skeleton.replace(
          width: 32,
          height: 32,
          replacement: const Bone.circle(size: 32),
          child: ActorAvatar.fromActor(actor: author, radius: 16),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (author != null)
                Text(
                  "@${author.preferredUsername}@${author.domain}",
                  style: theme.textTheme.labelLarge,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              Text(
                timeago.format(comment.created) +
                    (edited ? " (${l10n.edited})" : ""),
                style: theme.textTheme.labelSmall?.copyWith(color: Colors.grey),
              ),
              const SizedBox(height: 4),
              // Skeletonizer turns Html's rich text into a notched blob, so a
              // plain block stands in for it. The size is only set while
              // loading because Skeleton.replace also applies it to the child.
              Skeleton.replace(
                width: isSkeleton ? double.infinity : null,
                height: isSkeleton ? 36 : null,
                child: UserHtml(
                  data: comment.text,
                  author: author,
                  style: {
                    "body": Style(
                      padding: HtmlPaddings.zero,
                      margin: Margins.zero,
                    ),
                  },
                ),
              ),
            ],
          ),
        ),
        if (onEdit != null && onDelete != null)
          PopupMenuButton<_CommentAction>(
            icon: FaIcon(
              FontAwesomeIcons.ellipsisVertical,
              size: 14,
              color: Colors.grey[500],
            ),
            onSelected: (action) => switch (action) {
              _CommentAction.edit => onEdit!(),
              _CommentAction.delete => onDelete!(),
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: _CommentAction.edit,
                child: ListTile(
                  leading: const FaIcon(FontAwesomeIcons.pen, size: 18),
                  title: Text(l10n.edit),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem(
                value: _CommentAction.delete,
                child: ListTile(
                  leading: const FaIcon(
                    FontAwesomeIcons.trash,
                    size: 18,
                    color: Colors.red,
                  ),
                  title: Text(
                    l10n.delete,
                    style: const TextStyle(color: Colors.red),
                  ),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
      ],
    );
  }
}
