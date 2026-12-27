import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/actions/guard_online.dart';
import 'package:wanderer/components/async_loader.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/trail/comment_card.dart';
import 'package:wanderer/components/trail/comment_editor_sheet.dart';
import 'package:wanderer/entities/user_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/comment.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/comment_provider.dart';

class CommentList extends ConsumerWidget {
  final Trail trail;
  const CommentList({super.key, required this.trail});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final commentListAsync = ref.watch(commentProvider(trail.id));
    final user = ref.watch(authProvider).value;

    // Handled here because AsyncLoader drops the stack trace.
    if (commentListAsync.hasError) {
      return WandererError(
        err: commentListAsync.error!,
        stack: commentListAsync.stackTrace,
      );
    }

    return Padding(
      padding: const EdgeInsets.all(12.0),
      child: Column(
        children: [
          if (user != null) ...[
            _AddCommentField(
              user: user,
              onTap: () => _addComment(context, ref, user.actorId),
            ),
            const SizedBox(height: 8),
          ],
          AsyncLoader<List<Comment>>(
            asyncValue: commentListAsync,
            mockData: List.generate(3, (_) => Comment.mock()),
            keepValueWhileLoading: true,
            builder: (comments) =>
                _buildComments(context, ref, comments, user?.actorId),
          ),
        ],
      ),
    );
  }

  Widget _buildComments(
    BuildContext context,
    WidgetRef ref,
    List<Comment> comments,
    String? actorId,
  ) {
    return Column(
      children: [
        if (comments.isEmpty) ...[
          const SizedBox(height: 16),
          Center(
            child: SvgPicture.asset(
              "assets/svgs/empty_state_comment_${Theme.of(context).brightness.name}.svg",
              semanticsLabel: 'wanderer comment empty state',
              height: 120,
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              AppLocalizations.of(context)!.no_comments_so_far,
              style: Theme.of(context).textTheme.titleMedium!
                  .copyWith(color: Colors.grey),
            ),
          ),
        ] else
          for (final comment in comments)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: comment.author == actorId
                  ? CommentCard(
                      comment: comment,
                      onEdit: () => _editComment(context, ref, comment),
                      onDelete: () => _deleteComment(context, ref, comment),
                    )
                  : CommentCard(comment: comment),
            ),
      ],
    );
  }

  void _addComment(BuildContext context, WidgetRef ref, String actorId) {
    if (!guardOnline(ref, AppLocalizations.of(context)!)) return;
    final notifier = ref.read(commentProvider(trail.id).notifier);
    showCommentEditorSheet(
      context,
      onSubmit: (html) => notifier.create(text: html, actorId: actorId),
    );
  }

  void _editComment(BuildContext context, WidgetRef ref, Comment comment) {
    if (!guardOnline(ref, AppLocalizations.of(context)!)) return;
    final notifier = ref.read(commentProvider(trail.id).notifier);
    showCommentEditorSheet(
      context,
      initialText: comment.text,
      onSubmit: (html) => notifier.edit(comment, html),
    );
  }

  Future<void> _deleteComment(
    BuildContext context,
    WidgetRef ref,
    Comment comment,
  ) async {
    final l10n = AppLocalizations.of(context)!;
    if (!guardOnline(ref, l10n)) return;
    final notifier = ref.read(commentProvider(trail.id).notifier);
    final toasts = ref.read(toastProvider.notifier);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(l10n.delete_comment_confirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.delete, style: const TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    try {
      await notifier.delete(comment);
    } catch (e) {
      debugPrint('comment_list: deleting failed: $e');
      toasts.add(
        ToastMessage(
          type: ToastType.error,
          icon: FontAwesomeIcons.xmark,
          text: l10n.error_deleting_comment,
        ),
      );
    }
  }
}

/// Looks like a text field but only opens the editor sheet, so the rich text
/// engine starts when someone writes rather than whenever the tab is opened.
class _AddCommentField extends StatelessWidget {
  final UserEntity user;
  final VoidCallback onTap;

  const _AddCommentField({required this.user, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final borderRadius = BorderRadius.circular(6);

    return Row(
      children: [
        ActorAvatar(
          actorId: user.actorId,
          imageUrl: null,
          nameSeed: user.preferredUsername,
          radius: 16,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            button: true,
            child: Material(
              color: theme.inputDecorationTheme.fillColor,
              shape: RoundedRectangleBorder(
                borderRadius: borderRadius,
                side: BorderSide(color: theme.colorScheme.outline),
              ),
              child: InkWell(
                borderRadius: borderRadius,
                onTap: onTap,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.all(12),
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    AppLocalizations.of(context)!.add_comment,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
