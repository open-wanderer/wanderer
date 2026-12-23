import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/moderation/content_actions_menu.dart';
import 'package:wanderer/components/moderation/item_focus_nodes.dart';
import 'package:wanderer/components/trail/comment_card.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/comment.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/trail/comment_provider.dart';
import 'package:wanderer/util/moderation/author_label.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

class CommentList extends ConsumerStatefulWidget {
  final Trail trail;

  /// The blocked author whose comments are listed although they are blocked.
  final String? revealedAuthorId;

  /// Whether the trail is on this device. Blocking its author then leaves the
  /// screen as it is.
  final bool availableOffline;

  /// Takes focus when no comment with a menu is left after a block.
  final FocusNode? tabBarFocus;

  /// Called after the author of the trail was blocked from a comment, when
  /// the screen turns into the notice.
  final VoidCallback? onTrailAuthorBlocked;

  /// The author blocked on this screen, whose comments stay out of the list
  /// until a fresh answer replaces the one they were taken out of.
  final String? hiddenAuthorId;

  /// Called with the author of a comment after a block from its menu went
  /// through.
  final ValueChanged<String>? onRowAuthorBlocked;

  /// Called once when the list shows a fresh answer in place of the one the
  /// hidden author was taken out of.
  final VoidCallback? onHiddenAuthorReloaded;

  const CommentList({
    super.key,
    required this.trail,
    this.revealedAuthorId,
    this.availableOffline = false,
    this.tabBarFocus,
    this.onTrailAuthorBlocked,
    this.hiddenAuthorId,
    this.onRowAuthorBlocked,
    this.onHiddenAuthorReloaded,
  });

  @override
  ConsumerState<CommentList> createState() => _CommentListState();
}

class _CommentListState extends ConsumerState<CommentList> {
  final _nodes = ItemFocusNodes();
  List<String> _shown = const [];
  Set<String> _withMenu = const {};

  /// The answer the list was built with last.
  List<Comment>? _built;

  /// The answer the hidden author was taken out of. While the provider holds
  /// this very answer, which also holds during a reload and after a failed
  /// one, that author's comments stay out.
  List<Comment>? _hiddenFrom;

  /// Whether the hidden author was set before any answer was built. The first
  /// answer was asked for after the block, so it needs no filtering.
  bool _awaitsAnswer = false;

  @override
  void initState() {
    super.initState();
    _rememberAnswer();
  }

  @override
  void didUpdateWidget(CommentList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hiddenAuthorId != widget.hiddenAuthorId) _rememberAnswer();
  }

  void _rememberAnswer() {
    final hasHidden = widget.hiddenAuthorId != null;
    _hiddenFrom = hasHidden ? _built : null;
    _awaitsAnswer = hasHidden && _built == null;
  }

  /// Ends the hiding once [answer] is not the one the author was taken out
  /// of, and tells the screen after the frame.
  void _endHidingFor(List<Comment> answer) {
    if (_hiddenFrom == null && !_awaitsAnswer) return;
    if (identical(answer, _hiddenFrom)) return;
    _hiddenFrom = null;
    _awaitsAnswer = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onHiddenAuthorReloaded?.call();
    });
  }

  @override
  void dispose() {
    _nodes.dispose();
    super.dispose();
  }

  /// Whether blocking [authorId] turns the whole screen into the notice.
  bool _blocksTrailAuthor(String authorId) =>
      authorId == widget.trail.summaryAuthorActorId &&
      !widget.availableOffline &&
      authorId != widget.revealedAuthorId;

  void _onBlocked(List<String> before, int origin, String authorId) {
    if (authorId.isNotEmpty) widget.onRowAuthorBlocked?.call(authorId);
    if (_blocksTrailAuthor(authorId)) {
      widget.onTrailAuthorBlocked?.call();
      return;
    }
    focusAfterFrame(() {
      if (!mounted) return null;
      final target = focusTargetAfterRemoval(
        before,
        origin,
        _shown,
        hasTrigger: _withMenu.contains,
      );
      return target == null ? widget.tabBarFocus : _nodes.of(target);
    });
  }

  @override
  Widget build(BuildContext context) {
    final commentListAsync = ref.watch(
      commentProvider(widget.trail.id, showBlocked: widget.revealedAuthorId),
    );
    final blocks = ref.watch(blockedUsersProvider);
    final ownActorId = ref.watch(authProvider.select((a) => a.value?.actorId));

    return commentListAsync.when(
      data: (loaded) {
        if (widget.hiddenAuthorId != null) _endHidingFor(loaded);
        _built = loaded;
        final hidden = _hiddenFrom == null ? null : widget.hiddenAuthorId;
        final comments = [
          for (final c in withoutBlockedAuthors(
            loaded,
            blocks,
            (c) => authorIdOf(c.expand?.author, c.author),
            revealedAuthorId: widget.revealedAuthorId,
          ))
            if (hidden == null ||
                authorIdOf(c.expand?.author, c.author) != hidden)
              c,
        ];
        final ids = [for (final c in comments) c.id];
        _shown = ids;
        _withMenu = {
          for (final c in comments)
            if (hasContentActions(c.expand?.author, ownActorId)) c.id,
        };
        _nodes.keepOnly(ids);

        return Padding(
          padding: const EdgeInsets.all(12.0),
          child: Column(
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
              ] else ...[
                for (var i = 0; i < comments.length; i++)
                  CommentCard(
                    key: ValueKey(comments[i].id),
                    comment: comments[i],
                    menuFocusNode: _nodes.of(comments[i].id),
                    toastOnBlocked: !_blocksTrailAuthor(
                      comments[i].expand?.author.id ?? '',
                    ),
                    onAuthorBlocked: () =>
                        _onBlocked(ids, i, comments[i].expand?.author.id ?? ''),
                  ),
              ],
            ],
          ),
        );
      },
      error: (err, stack) => WandererError(err: err, stack: stack),
      loading: () => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24.0),
        child: Center(child: CircularProgressIndicator()),
      ),
    );
  }
}
