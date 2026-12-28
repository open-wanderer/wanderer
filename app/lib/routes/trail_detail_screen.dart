import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/components/async_loader.dart';
import 'package:wanderer/components/base/app_bar_spacer.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/moderation/blocked_content_state.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/moderation/blocked_reveal_bar.dart';
import 'package:wanderer/components/moderation/unavailable_content.dart';
import 'package:wanderer/components/trail/like_button.dart';
import 'package:wanderer/components/trail/trail_dropdown.dart';
import 'package:wanderer/components/trail/trail_panel.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/trail_sync_state.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/trail/local_trail_provider.dart';
import 'package:wanderer/provider/trail/trail_download_state_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/provider/trail/trail_provider.dart';
import 'package:wanderer/provider/trail/trail_sync_provider.dart';
import 'package:wanderer/actions/launch_navigation.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

class TrailDetailScreen extends ConsumerStatefulWidget {
  final String id;

  /// The local identity of a not-yet-uploaded trail. When set, [id] is empty
  /// (a local-sentinel id is blanked at the model boundary) and the screen
  /// reads its data from [localTrailProvider] instead of [trailProvider].
  final String? localId;

  const TrailDetailScreen({super.key, required this.id, this.localId});

  @override
  ConsumerState<TrailDetailScreen> createState() => _TrailDetailScreenState();
}

class _TrailDetailScreenState extends ConsumerState<TrailDetailScreen>
    with BlockedContentState {
  /// Keeps the menu's state when the like button leaves the app bar for the
  /// notice and returns.
  static const _menuKey = ValueKey('trail_menu');

  bool _isLaunching = false;
  late final ScrollController _scrollController = ScrollController();

  /// AppBar fade driven by scroll. A [ValueNotifier] consumed by a scoped
  /// builder around the AppBar alone — the old per-scroll-frame `setState`
  /// rebuilt the whole screen including `TrailPanel` (a full stats/photo
  /// subtree) on every scrolled pixel of the first 128.
  final ValueNotifier<double> _appBarOpacity = ValueNotifier<double>(0.0);

  /// Guards the retired-row redirect below: `addPostFrameCallback` inside
  /// `build()` re-schedules per rebuild, so without this the redirect was
  /// pushed once per frame until the route actually changed.
  bool _redirectScheduled = false;

  /// The block made from this screen, with the trail it was made on and the
  /// refresh count at that moment, until the record carries its own or a later
  /// reload shows there is none.
  ({String trailId, ViewerBlock block, int signal})? _madeHere;

  /// The author blocked on this screen whose comments and summit logs stay out
  /// of the lists until their reload lands. Only this screen holds it.
  String? _hiddenAuthorId;

  /// The block lifted from this screen. An answer on screen can still name it,
  /// also after the reload that follows the unblock failed.
  String? _liftedBlockId;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    ref.listenManual(contentRefreshProvider, (_, _) => _reloadServerTrail());
  }

  /// Loads the server's trail again on a refresh, also for a trail on this
  /// device, whose menu follows the block of the answer. A trail not uploaded
  /// yet is left alone. A request already on its way may have been answered
  /// before the change that raised the refresh, so it is dropped. The trail on
  /// screen stays until the answer replaces it.
  Future<void> _reloadServerTrail() async {
    if (widget.localId != null) return;
    final id = widget.id;
    final signal = ref.read(contentRefreshProvider);
    ref.invalidate(trailProvider(id));
    final Trail trail;
    try {
      trail = await ref.read(trailProvider(id).future);
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final made = _madeHere;
    if (trail.viewerBlock == null &&
        made != null &&
        made.trailId == trail.id &&
        signal > made.signal) {
      setState(() => _madeHere = null);
    }
    endRevealIfUnblocked(trail.viewerBlock ?? _madeHere?.block);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _appBarOpacity.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.hasClients) {
      const maxScrollDistance = 128.0;

      final double currentOffset = _scrollController.offset;
      final double newOpacity = (currentOffset / maxScrollDistance).clamp(
        0.0,
        1.0,
      );

      _appBarOpacity.value = newOpacity;
    }
  }

  @override
  Widget build(BuildContext context) {
    final localId = widget.localId;
    if (localId != null) {
      final trail = ref.watch(localTrailProvider(localId));
      if (trail == null) {
        // The second half: the row is gone because the upload
        // succeeded, and the trail now lives at its server route --
        // `serverIdForRetired` is the memo `_drainOne` populated the instant
        // it retired this row. Redirect there instead of showing a
        // dead end when it recorded one.
        final retiredServerId = ref
            .read(trailSyncProvider.notifier)
            .serverIdForRetired(localId);
        if (retiredServerId != null && !_redirectScheduled) {
          _redirectScheduled = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) context.pushReplacement('/trail/$retiredServerId');
          });
        }
        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const BackButtonIcon(),
              onPressed: () => context.pop(),
            ),
          ),
          body: Center(
            child: Text(AppLocalizations.of(context)!.trail_not_on_this_device),
          ),
        );
      }
      return _buildScreen(
        context,
        trail,
        panel: TrailPanel(
          trail: trail,
          scrollController: _scrollController,
          availableOffline: _availableOffline(trail),
        ),
      );
    }

    final trailAsync = ref.watch(trailProvider(widget.id));

    // Handled here rather than left to AsyncLoader: its `errorBuilder` is a
    // method, not a constructor param, and it renders `WandererError` with
    // neither a Scaffold nor the stack trace. Keep the error UX as it was.
    if (trailAsync.hasError && !trailAsync.hasValue) {
      if (isSuspendedContent(trailAsync.error!)) {
        return UnavailableContentScreen(
          title: AppLocalizations.of(context)!.content_not_available,
        );
      }
      return Scaffold(
        body: WandererError(
          err: trailAsync.error!,
          stack: trailAsync.stackTrace,
        ),
      );
    }

    // The server answers a request for a blocked author's trail like any
    // other and adds the viewer's block to it, so the first answer decides. A
    // trail on this device is shown whatever the answer says.
    final loaded = _withoutLifted(trailAsync.value);
    final blockMadeHere = _madeHereFor(loaded);
    final ownActorId = ref.watch(authProvider.select((a) => a.value?.actorId));
    final view = loaded == null
        ? BlockedView.content
        : blockedViewOf(
            viewerBlock: loaded.viewerBlock ?? blockMadeHere,
            authorId: loaded.summaryAuthorActorId,
            ownActorId: ownActorId,
            isRevealed: isRevealed,
            isDownloaded: _availableOffline(loaded),
          );
    if (view == BlockedView.notice) {
      return _buildScreen(
        context,
        // A block made from a row is unknown to the menu until the reload.
        loaded!.copyWith(viewerBlock: loaded.viewerBlock ?? blockMadeHere),
        isNotice: true,
        panel: _notice(loaded),
      );
    }

    // Only the panel goes through AsyncLoader. Skeletonizing the chrome too
    // turned every icon button into a filled circle bone -- three of them,
    // with the leading one butting into the date bone below -- and boned the
    // two bottom-bar buttons for actions that cannot be taken yet. The chrome
    // instead renders for real with its actions withheld until there is a
    // trail to act on, which also keeps the back button live during the fetch.
    //
    // `trailAsync.value` is null only on a first load; a refresh retains it,
    // so an optimistic like never flashes the mock.
    return _buildScreen(
      context,
      loaded,
      // A reload that fails leaves the trail on screen.
      panel: AsyncLoader<Trail>(
        asyncValue: trailAsync.hasError && trailAsync.hasValue
            ? AsyncData(trailAsync.requireValue)
            : trailAsync,
        mockData: Trail.mock(),
        keepValueWhileLoading: true,
        builder: (trail) => TrailPanel(
          trail: trail,
          scrollController: _scrollController,
          availableOffline: _availableOffline(trail),
          headingFocus: headingFocus,
          revealedAuthorId: revealedActorId,
          onAuthorBlocked: _onAuthorBlocked,
          hiddenAuthorId: _hiddenAuthorId == revealedActorId
              ? null
              : _hiddenAuthorId,
          onRowAuthorBlocked: (authorId) =>
              setState(() => _hiddenAuthorId = authorId),
          onHiddenAuthorReloaded: () => setState(() => _hiddenAuthorId = null),
          banner: revealedActorId == null
              ? null
              : BlockedRevealBar(
                  isUnblocking: isUnblocking,
                  onHide: hideAgain,
                  onUnblock: () =>
                      _unblock(revealedActorId!, _acct(trail), trail),
                ),
        ),
      ),
    );
  }

  /// [trail] without the block that was lifted from this screen.
  Trail? _withoutLifted(Trail? trail) {
    final lifted = _liftedBlockId;
    if (lifted == null || trail?.viewerBlock?.id != lifted) return trail;
    return trail!.copyWith(viewerBlock: null);
  }

  /// The block made from this screen for [trail], or null when none was made
  /// for it or its record carries a block of its own.
  ViewerBlock? _madeHereFor(Trail? trail) {
    final made = _madeHere;
    if (made == null || trail == null) return null;
    if (trail.viewerBlock != null) {
      // The record holds the block from now on; this is read while building,
      // which has no screen to update.
      _madeHere = null;
      return null;
    }
    return made.trailId == trail.id ? made.block : null;
  }

  /// Lifts the block on [authorId] with the id the record of [trail] names.
  Future<void> _unblock(String authorId, String acct, Trail trail) async {
    final made = _madeHere;
    final blockId =
        trail.viewerBlock?.id ??
        (made != null && made.trailId == trail.id ? made.block.id : null);
    if (blockId == null) return;
    final done = await unblock(actorId: authorId, acct: acct, blockId: blockId);
    if (done && mounted) _forgetBlock(blockId);
  }

  void _forgetBlock(String blockId) {
    setState(() {
      _madeHere = null;
      _hiddenAuthorId = null;
      _liftedBlockId = blockId;
    });
  }

  bool _availableOffline(Trail trail) => ref
      .watch(trailLibraryProvider)
      .any((t) => t.id.isNotEmpty && t.id == trail.id);

  bool _isDownloadedId(String id) =>
      id.isNotEmpty && ref.read(trailLibraryProvider).any((t) => t.id == id);

  String _acct(Trail trail) {
    final author = trail.expand?.author;
    return author == null
        ? ''
        : actorHandle(author.preferredUsername, author.domain);
  }

  /// The trail of a user the viewer blocked, in place of the trail.
  Widget _notice(Trail trail) {
    final authorId = trail.summaryAuthorActorId!;
    final acct = _acct(trail);
    return SingleChildScrollView(
      controller: _scrollController,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppBarSpacer(),
          BlockedNotice(
            kind: BlockedContentKind.trail,
            acct: acct,
            isUnblocking: isUnblocking,
            titleFocusNode: noticeFocus,
            showAnywayFocusNode: showAnywayFocus,
            isRevealing: isRevealing,
            hasRevealError: hasRevealError,
            isUnavailable: isUnavailable,
            onUnblock: () => _unblock(authorId, acct, trail),
            // The answer only tells whether the viewer may still see the
            // trail, for example after a share ended with the block. The
            // panel keeps using the trail the provider already holds.
            onShowAnyway: () => reveal<void>(
              () => checkTrailAccess(
                ref.read(apiProvider),
                widget.id,
                showBlocked: authorId,
              ),
              actorId: authorId,
            ),
          ),
        ],
      ),
    );
  }

  /// A block of the trail's author. A trail on this device stays as it is and
  /// the menu toasts. For any other trail the block that was created turns the
  /// screen into the notice at once.
  void _onAuthorBlocked(ViewerBlock block) {
    if (widget.localId != null) return;
    if (_isDownloadedId(widget.id)) {
      final authorId = ref
          .read(trailProvider(widget.id))
          .value
          ?.summaryAuthorActorId;
      if (authorId != null) setState(() => _hiddenAuthorId = authorId);
      return;
    }
    setState(
      () => _madeHere = (
        trailId: widget.id,
        block: block,
        signal: ref.read(contentRefreshProvider),
      ),
    );
    focusNotice();
  }

  void _onAuthorUnblocked(String blockId) {
    _forgetBlock(blockId);
    focusHeading();
  }

  /// The screen's chrome. [trail] is null while the first fetch is in flight —
  /// the app bar actions and the bottom action bar are withheld until then,
  /// since none of them has anything to act on. The body's reserved bottom
  /// padding stays constant either way, so nothing shifts when data lands.
  Widget _buildScreen(
    BuildContext context,
    Trail? trail, {
    required Widget panel,
    bool isNotice = false,
  }) {
    final theme = Theme.of(context);
    final isUnsynced = trail != null && isUnsyncedState(trail.syncState);
    final availableOffline = trail != null && _availableOffline(trail);
    final isDownloading =
        trail != null &&
        trail.id.isNotEmpty &&
        ref.watch(downloadingTrailIdsProvider).contains(trail.id);
    // The action bar is pinned to the screen edge, so it pads itself clear
    // of the system navigation bar (edge-to-edge on Android 15+).
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      extendBodyBehindAppBar: true,
      // Scoped to the notifier: only the AppBar rebuilds as the scroll fade
      // progresses — see [_appBarOpacity].
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: ValueListenableBuilder<double>(
          valueListenable: _appBarOpacity,
          builder: (context, opacity, _) => AppBar(
            leading: IconButton(
              icon: const BackButtonIcon(),
              onPressed: () => context.pop(),
              style: IconButton.styleFrom(
                backgroundColor: theme.colorScheme.surface.withValues(
                  alpha: 1.0 - opacity,
                ),
              ),
            ),

            backgroundColor: theme.colorScheme.surface.withValues(
              alpha: opacity,
            ),

            shadowColor: Colors.black.withValues(alpha: opacity * 0.15),
            elevation: opacity > 0 ? 2 : 0,

            scrolledUnderElevation: 0,

            actions: [
              if (trail != null) ...[
                if (!isUnsynced && !isNotice) ...[
                  LikeButton(trail: trail),
                  const SizedBox(width: 8),
                ],
                TrailDropdown(
                  key: _menuKey,
                  trail: trail,
                  availableOffline: availableOffline,
                  isBlockedNotice: isNotice,
                  liftedBlockId: _liftedBlockId,
                  onBlocked: _onAuthorBlocked,
                  onUnblocked: _onAuthorUnblocked,
                ),
              ],
            ],
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.only(bottom: 72 + bottomInset),
              child: panel,
            ),
          ),

          if (trail != null && !isNotice)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                color: theme.scaffoldBackgroundColor,
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomInset),
                child: Row(
                  children: isUnsynced
                      ? [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () async {
                                await context.push(
                                  '/trail/create/edit',
                                  extra: trail,
                                );
                                if (!mounted) return;
                                final lid = trail.localId;
                                if (lid != null) {
                                  ref.invalidate(localTrailProvider(lid));
                                }
                              },
                              icon: const FaIcon(FontAwesomeIcons.pen),
                              label: _BarLabel(
                                AppLocalizations.of(context)!.edit,
                              ),
                            ),
                          ),
                        ]
                      : [
                          if (!availableOffline) ...[
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: isDownloading
                                    ? null
                                    : () => ref
                                          .read(
                                            downloadingTrailIdsProvider
                                                .notifier,
                                          )
                                          .download(trail),
                                icon: isDownloading
                                    ? SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurface,
                                        ),
                                      )
                                    : FaIcon(
                                        FontAwesomeIcons.download,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface,
                                      ),
                                label: _BarLabel(
                                  AppLocalizations.of(context)!.download,
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurface,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: _isLaunching
                                  ? null
                                  : () async {
                                      setState(() => _isLaunching = true);
                                      await launchNavigation(
                                        context: context,
                                        ref: ref,
                                        trail: trail,
                                      );
                                      if (mounted) {
                                        setState(() => _isLaunching = false);
                                      }
                                    },
                              icon: _isLaunching
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const FaIcon(
                                      FontAwesomeIcons.locationArrow,
                                    ),
                              label: _BarLabel(
                                AppLocalizations.of(context)!.navigate,
                              ),
                            ),
                          ),
                        ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The label of a button in the bottom bar. It shrinks to one line where large
/// text has no room, so the bar keeps the height the page leaves for it.
class _BarLabel extends StatelessWidget {
  const _BarLabel(this.text, {this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, style: style, maxLines: 1),
  );
}
