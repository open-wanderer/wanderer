import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/moderation/content_actions_menu.dart';
import 'package:wanderer/components/moderation/item_focus_nodes.dart';
import 'package:wanderer/components/trail/summit_log_card.dart';
import 'package:wanderer/components/trail/summit_log_elevation_menu.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/trail/summit_log_provider.dart';
import 'package:wanderer/util/moderation/author_label.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

class SummitLogList extends ConsumerStatefulWidget {
  final Trail trail;

  /// Whether the trail is on this device. Blocking its author then leaves the
  /// screen as it is.
  final bool availableOffline;

  /// Takes focus when no log with a menu is left after a block.
  final FocusNode? tabBarFocus;

  /// Called after the author of the trail was blocked from a log, when the
  /// screen turns into the notice.
  final VoidCallback? onTrailAuthorBlocked;

  /// The author blocked on this screen, whose logs stay out of the list until
  /// a fresh answer replaces the one they were taken out of.
  final String? hiddenAuthorId;

  /// Called with the author of a log after a block from its menu went through.
  final ValueChanged<String>? onRowAuthorBlocked;

  /// Called once when the list shows a fresh answer in place of the one the
  /// hidden author was taken out of.
  final VoidCallback? onHiddenAuthorReloaded;

  const SummitLogList({
    super.key,
    required this.trail,
    this.availableOffline = false,
    this.tabBarFocus,
    this.onTrailAuthorBlocked,
    this.hiddenAuthorId,
    this.onRowAuthorBlocked,
    this.onHiddenAuthorReloaded,
  });

  @override
  ConsumerState<SummitLogList> createState() => _SummitLogListState();
}

class _SummitLogListState extends ConsumerState<SummitLogList> {
  final _nodes = ItemFocusNodes();
  List<String> _shown = const [];
  Set<String> _withMenu = const {};

  /// The answer the list was built with last.
  List<SummitLog>? _built;

  /// The answer the hidden author was taken out of. While the provider holds
  /// this very answer, which also holds during a reload and after a failed
  /// one, that author's logs stay out.
  List<SummitLog>? _hiddenFrom;

  /// Whether the hidden author was set before any answer was built. The first
  /// answer was asked for after the block, so it needs no filtering.
  bool _awaitsAnswer = false;

  @override
  void initState() {
    super.initState();
    _rememberAnswer();
  }

  @override
  void didUpdateWidget(SummitLogList oldWidget) {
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
  void _endHidingFor(List<SummitLog> answer) {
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
      authorId == widget.trail.summaryAuthorActorId && !widget.availableOffline;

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

  /// Whether the card of [log] carries the block menu. The elevation menu of
  /// the viewer's own logs takes that place there.
  bool _hasBlockMenu(SummitLog log, String? ownActorId) =>
      !summitLogHasElevationMenu(log, ownActorId) &&
      hasContentActions(log.expand?.author, ownActorId);

  @override
  Widget build(BuildContext context) {
    final summitLogListAsync = ref.watch(
      summitLogListProvider(widget.trail.id),
    );
    final blocks = ref.watch(blockedUsersProvider);
    final ownActorId = ref.watch(authProvider.select((a) => a.value?.actorId));

    return summitLogListAsync.when(
      data: (loaded) {
        if (widget.hiddenAuthorId != null) _endHidingFor(loaded);
        _built = loaded;
        final hidden = _hiddenFrom == null ? null : widget.hiddenAuthorId;
        final summitlogs = [
          for (final sl in withoutBlockedAuthors(
            loaded,
            blocks,
            (sl) => authorIdOf(sl.expand?.author, sl.author),
          ))
            if (hidden == null ||
                authorIdOf(sl.expand?.author, sl.author) != hidden)
              sl,
        ];
        final ids = [for (final sl in summitlogs) sl.id];
        _shown = ids;
        _withMenu = {
          for (final sl in summitlogs)
            if (_hasBlockMenu(sl, ownActorId)) sl.id,
        };
        _nodes.keepOnly(ids);

        return Padding(
          padding: const EdgeInsets.all(12.0),
          child: Column(
            children: [
              if (summitlogs.isEmpty) ...[
                const SizedBox(height: 16),
                Center(
                  child: SvgPicture.asset(
                    "assets/svgs/empty_state_waypoint_${Theme.of(context).brightness.name}.svg",
                    semanticsLabel: 'wanderer comment empty state',
                    height: 120,
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    AppLocalizations.of(context)!.no_data,
                    style: Theme.of(context).textTheme.titleMedium!
                        .copyWith(color: Colors.grey),
                  ),
                ),
              ] else ...[
                for (var i = 0; i < summitlogs.length; i++)
                  SummitLogCard(
                    key: ValueKey(summitlogs[i].id),
                    summitLog: summitlogs[i],
                    menuFocusNode: _nodes.of(summitlogs[i].id),
                    toastOnBlocked: !_blocksTrailAuthor(
                      summitlogs[i].expand?.author?.id ?? '',
                    ),
                    onAuthorBlocked: () => _onBlocked(
                      ids,
                      i,
                      summitlogs[i].expand?.author?.id ?? '',
                    ),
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
