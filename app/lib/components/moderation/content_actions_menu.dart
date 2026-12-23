import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/actions/block_user.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/routes/report_screen.dart';
import 'package:wanderer/util/format.dart';

enum _ContentAction { report, block, unblock }

/// Whether the menu has anything to offer for content written by [author]:
/// the author is known and is somebody else than the signed-in user.
bool hasContentActions(Actor? author, String? ownActorId) =>
    author != null &&
    author.id.isNotEmpty &&
    ownActorId != null &&
    author.id != ownActorId;

/// The "..." menu for content written by someone else. Renders nothing for
/// the signed-in user's own content.
class ContentActionsMenu extends ConsumerStatefulWidget {
  /// The author of the content the menu belongs to.
  final Actor author;

  /// The content the menu belongs to, which adds Report to the menu. Left out
  /// for the profile of a server itself.
  final ReportTarget? reportTarget;

  /// The block of the signed-in user on [author], as the record of the content
  /// names it. The menu offers Unblock from it and lifts that block. Callers
  /// that leave it out are decided from the block set.
  final ViewerBlock? viewerBlock;

  /// Called after a block went through, with the block that was created. A
  /// block made from the report form creates none the menu can hand over, so
  /// it passes null.
  final ValueChanged<ViewerBlock?>? onBlocked;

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

  /// Whether the trigger is the one for the cards of a list: 48 x 48 dp with a
  /// small icon, so identical triggers can sit in every card.
  final bool card;

  /// Focus node of the trigger of a [card], so the list can move focus to it.
  final FocusNode? triggerFocusNode;

  const ContentActionsMenu({
    super.key,
    required this.author,
    this.reportTarget,
    this.viewerBlock,
    this.onBlocked,
    this.onUnblocked,
    this.triggerLabel,
    this.iconSize = 18,
    this.toastOnBlocked = false,
    this.overContent = false,
    this.card = false,
    this.triggerFocusNode,
  });

  @override
  ConsumerState<ContentActionsMenu> createState() => _ContentActionsMenuState();
}

class _ContentActionsMenuState extends ConsumerState<ContentActionsMenu> {
  /// The block made from this menu. The record does not carry it until it is
  /// loaded again, so the menu keeps it until then.
  ViewerBlock? _madeBlock;

  @override
  void didUpdateWidget(ContentActionsMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.author.id != widget.author.id || widget.viewerBlock != null) {
      _madeBlock = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final author = widget.author;
    final ownActorId = ref.watch(authProvider.select((a) => a.value?.actorId));
    if (!hasContentActions(author, ownActorId)) {
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context)!;
    final inSet = ref.watch(
      blockedUsersProvider.select((s) => s.contains(author.id)),
    );
    final blocked = _blocked(inSet);

    final colors = Theme.of(context).colorScheme;

    if (widget.card) {
      // The popup menu button takes no focus node for its trigger, so the
      // trigger is a plain button that opens the same menu at its own place.
      return Builder(
        builder: (triggerContext) => IconButton(
          focusNode: widget.triggerFocusNode,
          tooltip:
              widget.triggerLabel ??
              MaterialLocalizations.of(context).showMenuTooltip,
          style: IconButton.styleFrom(
            fixedSize: const Size.square(48),
            minimumSize: const Size.square(48),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: FaIcon(
            FontAwesomeIcons.ellipsisVertical,
            size: 16,
            color: colors.onSurface.withValues(alpha: 0.6),
          ),
          onPressed: () => _open(triggerContext, blocked),
        ),
      );
    }

    return PopupMenuButton<_ContentAction>(
      tooltip: widget.triggerLabel,
      offset: widget.overContent ? const Offset(0, 48) : Offset.zero,
      style: widget.overContent
          ? IconButton.styleFrom(backgroundColor: colors.surface)
          : null,
      icon: FaIcon(
        FontAwesomeIcons.ellipsisVertical,
        size: widget.iconSize,
        color: widget.overContent
            ? colors.onSurface
            : colors.onSurface.withValues(alpha: 0.6),
      ),
      onSelected: (action) => _onSelected(context, action),
      itemBuilder: (context) => _items(l10n, blocked),
    );
  }

  bool _blocked(bool inSet) =>
      widget.viewerBlock != null || _madeBlock != null || inSet;

  ReportTarget? get _target {
    final target = widget.reportTarget;
    if (target == null || target.isInstance) return null;
    final inSet = ref.read(blockedUsersProvider).contains(widget.author.id);
    return target.withAuthorBlocked(_blocked(inSet));
  }

  List<PopupMenuEntry<_ContentAction>> _items(
    AppLocalizations l10n,
    bool blocked,
  ) => [
    if (_target case final target?)
      PopupMenuItem(
        value: _ContentAction.report,
        child: ListTile(
          leading: const FaIcon(FontAwesomeIcons.flag, size: 18),
          title: Text(reportTitle(l10n, target.kind)),
          contentPadding: EdgeInsets.zero,
        ),
      ),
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
  ];

  /// Opens the menu over the trigger and runs the chosen action.
  Future<void> _open(BuildContext triggerContext, bool blocked) async {
    final box = triggerContext.findRenderObject() as RenderBox;
    final overlay =
        Navigator.of(triggerContext).overlay!.context.findRenderObject()
            as RenderBox;
    final position = RelativeRect.fromRect(
      Rect.fromPoints(
        box.localToGlobal(Offset.zero, ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
      ),
      Offset.zero & overlay.size,
    );
    final action = await showMenu<_ContentAction>(
      context: triggerContext,
      position: position,
      items: _items(AppLocalizations.of(triggerContext)!, blocked),
    );
    if (action == null || !triggerContext.mounted) return;
    await _onSelected(triggerContext, action);
  }

  Future<void> _onSelected(BuildContext context, _ContentAction action) async {
    final author = widget.author;
    switch (action) {
      case _ContentAction.report:
        final target = _target;
        if (target == null) return;
        final blockedFromReport = await openReport(
          context,
          ref,
          target,
          toastOnBlocked: widget.toastOnBlocked,
        );
        if (blockedFromReport) widget.onBlocked?.call(null);
      case _ContentAction.block:
        final block = await confirmAndBlockUser(
          context,
          ref,
          author,
          toastOnDone: widget.toastOnBlocked,
        );
        if (block == null) return;
        if (mounted) setState(() => _madeBlock = block);
        widget.onBlocked?.call(block);
      case _ContentAction.unblock:
        final done = await unblockUser(
          context,
          ref,
          actorId: author.id,
          acct: actorHandle(author.preferredUsername, author.domain),
          blockId: (widget.viewerBlock ?? _madeBlock)?.id,
        );
        if (!done) return;
        if (mounted) setState(() => _madeBlock = null);
        widget.onUnblocked?.call();
    }
  }
}
