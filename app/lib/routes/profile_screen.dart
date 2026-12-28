import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/async_loader.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/list/list_card.dart';
import 'package:wanderer/components/moderation/blocked_content_state.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/moderation/blocked_reveal_bar.dart';
import 'package:wanderer/components/moderation/content_actions_menu.dart';
import 'package:wanderer/components/moderation/unavailable_content.dart';
import 'package:wanderer/components/profile/feed_item_card.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';
import 'package:wanderer/provider/profile/follow_provider.dart';
import 'package:wanderer/provider/profile/profile_counts_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/profile/profile_local_trail_count_provider.dart';
import 'package:wanderer/provider/profile/profile_lists_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/util/async_value.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  final String? handle;
  const ProfileScreen({super.key, this.handle});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen>
    with BlockedContentState<ProfileScreen> {
  late final ScrollController _scrollController;

  /// Keeps the first page of a revealed feed loaded until the screen watches
  /// it itself.
  ProviderSubscription<AsyncValue<ProfileFeedState>>? _feedHold;

  /// The block made from this screen's menu, until a later load shows there
  /// is none.
  ({String actorId, ViewerBlock block})? _madeHere;

  /// The block lifted from this screen. The record still names it until the
  /// next load, and the screen no longer shows it as blocked.
  String? _liftedBlockId;

  bool get isOwn => widget.handle == null;

  /// Resolves the handle to use for data providers.
  /// For own profile, reads from authProvider; for remote, uses widget.handle.
  String? get _handle =>
      widget.handle ?? "@${ref.read(authProvider).value?.preferredUsername}";

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void clearRevealed() => _releaseFeedHold();

  void _releaseFeedHold() {
    _feedHold?.close();
    _feedHold = null;
  }

  Future<ProfileFeedState> _loadRevealedFeed(String handle, String actorId) {
    _releaseFeedHold();
    final provider = profileFeedProvider(handle, showBlocked: actorId);
    _feedHold = ref.listenManual(provider, (_, _) {});
    return ref.read(provider.future);
  }

  void _releaseFeedHoldAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _releaseFeedHold());
  }

  void _onScroll() {
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    if (pos.maxScrollExtent <= 0) return;
    if (pos.extentAfter < kPagedPrefetchExtent) {
      final h = _handle;
      if (h == null) return;
      final provider = profileFeedProvider(h, showBlocked: revealedActorId);
      final feed = ref.read(provider);
      if (feed.value?.hasMore == true && !feed.isLoading) {
        ref.read(provider.notifier).loadNextPage();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final actorAsync = widget.handle != null
        ? ref.watch(profileProvider(widget.handle!))
        : ref.watch(ownProfileProvider);
    if (widget.handle != null) {
      ref.listen(profileProvider(widget.handle!), _onActor);
    } else {
      ref.listen(ownProfileProvider, _onActor);
    }

    // Own-profile offline resilience lives in `ownProfileProvider`, which
    // falls back to the actor cached on UserEntity — so the data branch below
    // renders the real profile layout offline and only the network-bound
    // sections (counts, lists, feed) degrade. The error branch is reached
    // solely when there is no cached actor at all (a pre-upgrade install that
    // has not completed an auth refresh yet); offline, that still needs to
    // keep the settings gear reachable.
    //
    // A load that replaces a profile already on screen keeps it there, also
    // when that load fails.
    return Scaffold(
      body: actorAsync.when(
        skipLoadingOnReload: true,
        skipError: true,
        data: (actor) => _buildProfile(actor),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: isOwn ? _buildOwnProfileError : _buildRemoteProfileError,
      ),
    );
  }

  void _onActor(AsyncValue<Actor>? previous, AsyncValue<Actor> next) {
    // A load that replaces the profile holds the old one as data meanwhile.
    if (next is! AsyncData<Actor> || next.isLoading) return;
    final actor = next.value;
    final made = _madeHere;
    if (made != null && made.actorId == actor.id && actor.viewerBlock == null) {
      setState(() => _madeHere = null);
    }
    endRevealIfUnblocked(actor.viewerBlock ?? _madeHere?.block);
  }

  /// The block that covers [actor] as far as this screen knows: the one the
  /// record names or the one made from this screen, less one that was lifted
  /// from it.
  ViewerBlock? _blockOf(Actor actor) {
    final made = _madeHere;
    final block =
        actor.viewerBlock ??
        (made != null && made.actorId == actor.id ? made.block : null);
    return block != null && block.id == _liftedBlockId ? null : block;
  }

  void _onBlocked(Actor actor, ViewerBlock block) {
    setState(() {
      _madeHere = (actorId: actor.id, block: block);
      _liftedBlockId = null;
    });
    focusNotice();
  }

  void _onUnblocked(ViewerBlock? lifted) {
    setState(() {
      _madeHere = null;
      _liftedBlockId = lifted?.id;
    });
    focusHeading();
  }

  Future<void> _unblock(Actor actor, String acct, ViewerBlock? block) async {
    if (block == null) return;
    final done = await unblock(
      actorId: actor.id,
      acct: acct,
      blockId: block.id,
    );
    if (done && mounted) _onUnblocked(block);
  }

  /// Own-profile error fallback for the no-cached-actor case. Offline it shows
  /// the shared offline state under an app bar that still carries the settings
  /// gear, so settings never become unreachable; online it is a plain error.
  Widget _buildOwnProfileError(Object err, StackTrace? stack) {
    if (ref.watch(onlineStatusProvider)) {
      return WandererError(err: err, stack: stack);
    }

    final l10n = AppLocalizations.of(context)!;
    return Column(
      children: [
        AppBar(
          actions: [
            IconButton(
              icon: const FaIcon(FontAwesomeIcons.gear, size: 16),
              onPressed: () => context.push('/settings'),
            ),
          ],
        ),
        Expanded(
          child: WandererOfflineState(
            title: l10n.offline_title,
            body: l10n.offline_profile_body,
            retryLabel: l10n.offline_try_again,
            onRetry: () async {
              final online = await ref
                  .read(onlineStatusProvider.notifier)
                  .refresh();
              if (online) ref.invalidate(ownProfileProvider);
            },
          ),
        ),
      ],
    );
  }

  /// The remote-profile (another user's) fetch-error fallback — there is no
  /// cached identity to fall back to for someone else's profile, so this
  /// stays a plain [WandererError], unlike the own-profile path above.
  Widget _buildRemoteProfileError(Object err, StackTrace? stack) {
    if (err is SuspendedProfileException) {
      final l10n = AppLocalizations.of(context)!;
      return UnavailableContentScreen(
        title: l10n.account_suspended,
        body: l10n.account_suspended_profile_hint,
        handle: err.handle,
      );
    }
    return WandererError(err: err, stack: stack);
  }

  Widget _buildProfile(Actor actor) {
    final h = _handle;
    final ownActorId = ref.watch(authProvider.select((a) => a.value?.actorId));
    final block = _blockOf(actor);
    final view = blockedViewOf(
      viewerBlock: block,
      authorId: actor.id,
      ownActorId: ownActorId,
      isRevealed: isRevealed,
      isDownloaded: false,
    );
    final blocked = view == BlockedView.notice;
    final showBlocked = revealedActorId;
    final acct = actorHandle(actor.preferredUsername, actor.domain);

    return RefreshIndicator(
      color: Theme.of(context).colorScheme.onSurface,
      onRefresh: () async {
        if (widget.handle != null) {
          ref.invalidate(profileProvider(widget.handle!));
        } else {
          ref.invalidate(ownProfileProvider);
        }
        if (h != null) {
          ref.invalidate(profileFeedProvider(h, showBlocked: showBlocked));
          ref.invalidate(profileListsProvider(h, showBlocked: showBlocked));
          // Recomputed from the store rather than fetched, so nothing else
          // pushes it: a capture saved since this screen was built only shows
          // up on an explicit refresh.
          ref.invalidate(profileLocalTrailCountProvider(h));
        }
      },
      child: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 200,
            surfaceTintColor: Theme.of(context).colorScheme.surface,
            flexibleSpace: FlexibleSpaceBar(
              // Ends before the action buttons, of 48 each.
              titlePadding: EdgeInsets.fromLTRB(
                isOwn ? 16 : 72,
                0,
                isOwn ? 96 : 48,
                12,
              ),
              title: Builder(
                builder: (context) {
                  final settings = context
                      .dependOnInheritedWidgetOfExactType<
                        FlexibleSpaceBarSettings
                      >();
                  const fadeRange = 16.0;
                  final opacity = settings == null
                      ? 0.0
                      : 1.0 -
                            ((settings.currentExtent - settings.minExtent) /
                                    fadeRange)
                                .clamp(0.0, 1.0);
                  return Opacity(
                    opacity: opacity,
                    // Two lines fill the bar already. The header above shows
                    // the same names at the full text size.
                    child: MediaQuery.withClampedTextScaling(
                      maxScaleFactor: 1.1,
                      child: Row(
                        children: [
                          ActorAvatar.fromActor(actor: actor, radius: 16),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  actor.preferredUsername,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyLarge!
                                      .copyWith(fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  actorHandle(
                                    actor.preferredUsername,
                                    actor.domain,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelMedium!
                                      .copyWith(fontWeight: FontWeight.normal),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              centerTitle: false,
              background: _ProfileHeaderBackground(
                actor: actor,
                isOwn: isOwn,
                showJoined: !blocked,
                nameFocusNode: headingFocus,
              ),
            ),
            actions: _actionButtons(actor, block),
          ),

          if (blocked)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 16),
                child: BlockedNotice(
                  kind: BlockedContentKind.profile,
                  acct: acct,
                  isUnblocking: isUnblocking,
                  titleFocusNode: noticeFocus,
                  showAnywayFocusNode: showAnywayFocus,
                  isRevealing: isRevealing,
                  hasRevealError: hasRevealError,
                  isUnavailable: isUnavailable,
                  onUnblock: () => _unblock(actor, acct, block),
                  onShowAnyway: h == null
                      ? null
                      : () => reveal(
                          () => _loadRevealedFeed(h, actor.id),
                          actorId: actor.id,
                          onLoaded: (_) => _releaseFeedHoldAfterFrame(),
                        ),
                ),
              ),
            )
          else ...[
            if (showBlocked != null)
              SliverToBoxAdapter(
                child: BlockedRevealBar(
                  isUnblocking: isUnblocking,
                  onHide: hideAgain,
                  onUnblock: () => _unblock(actor, acct, block),
                ),
              ),

            // Bio section
            SliverToBoxAdapter(
              child: _BioSection(summary: actor.summary, isOwn: isOwn),
            ),

            // Stats row — follower/following counts + follow button
            SliverToBoxAdapter(
              child: _StatsRow(
                actor: actor,
                isOwn: isOwn,
                showFollow: showBlocked == null,
                handle: _handle,
              ),
            ),

            if (h != null)
              // Trail / list count cards
              SliverToBoxAdapter(
                child: _CountsRow(
                  handle: h,
                  actorId: actor.id,
                  showBlocked: showBlocked,
                ),
              ),

            // Lists heading + preview
            if (h != null)
              SliverToBoxAdapter(
                child: _ListsPreview(handle: h, showBlocked: showBlocked),
              ),

            // Feed
            if (h != null)
              SliverToBoxAdapter(
                child: _FeedSection(
                  handle: h,
                  actor: actor,
                  isOwn: isOwn,
                  showBlocked: showBlocked,
                ),
              ),
          ],

          // Bottom padding -- inside the shell's `extendBody` Scaffold the
          // bottom inset is the nav bar's full height, which overlaps the page.
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 24),
          ),
        ],
      ),
    );
  }

  List<Widget> _actionButtons(Actor actor, ViewerBlock? block) {
    if (isOwn) {
      return [
        IconButton(
          icon: const FaIcon(FontAwesomeIcons.gear, size: 16),
          onPressed: () => context.push('/settings'),
        ),
        IconButton(
          icon: const FaIcon(FontAwesomeIcons.shareNodes, size: 16),
          onPressed: () => context.push('/profile/share'),
        ),
      ];
    } else {
      return [
        ContentActionsMenu(
          author: actor,
          reportTarget: ReportTarget.profile(actor),
          iconSize: 16,
          viewerBlock: block,
          onBlocked: (made) => _onBlocked(actor, made),
          onUnblocked: () => _onUnblocked(block),
        ),
      ];
    }
  }
}

// ---------------------------------------------------------------------------
// Header background — avatar, handle, joined date, follower/following counts
// ---------------------------------------------------------------------------

class _ProfileHeaderBackground extends StatelessWidget {
  final Actor actor;
  final bool isOwn;
  final bool showJoined;
  final FocusNode nameFocusNode;
  const _ProfileHeaderBackground({
    required this.actor,
    required this.isOwn,
    required this.showJoined,
    required this.nameFocusNode,
  });

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toString();
    final joinedDate = DateFormat.yMMMM(locale).format(actor.created);
    final handleDisplay = actorHandle(actor.preferredUsername, actor.domain);

    // The header has a fixed height, so a long handle at a large text size
    // scales the whole block down instead of overflowing it.
    return SafeArea(
      child: Center(
        child: LayoutBuilder(
          builder: (context, constraints) => FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: constraints.maxWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ActorAvatar.fromActor(actor: actor, radius: 44),
                  const SizedBox(height: 8),
                  Focus(
                    focusNode: nameFocusNode,
                    child: Text(
                      actor.username,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    handleDisplay,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurface
                          .withValues(alpha: 0.6),
                    ),
                  ),
                  if (showJoined) ...[
                    const SizedBox(height: 8),
                    Text(
                      '${AppLocalizations.of(context)!.joined} $joinedDate',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.onSurface
                            .withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bio section — show more / show less expand/collapse
// ---------------------------------------------------------------------------

class _BioSection extends StatefulWidget {
  final String? summary;
  final bool isOwn;

  const _BioSection({required this.summary, required this.isOwn});

  @override
  State<_BioSection> createState() => _BioSectionState();
}

class _BioSectionState extends State<_BioSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    if (summary == null || summary.isEmpty) {
      final l10n = AppLocalizations.of(context)!;
      // Styled like _FeedEmptyState; your own profile gets a way to fill it.
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.no_bio_yet, style: Theme.of(context).textTheme.bodySmall),
            if (widget.isOwn) ...[
              const SizedBox(height: 12),
              WandererButton(
                primary: false,
                onPressed: () => context.push('/settings/account'),
                child: Text(l10n.add_bio),
              ),
            ],
          ],
        ),
      );
    }

    const bioMaxLength = 150;
    final preview = formatHtmlAsTextPreview(summary, bioMaxLength);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (preview.truncated && !_expanded)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '${preview.text}…',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            Html(data: summary),
          if (preview.truncated)
            TextButton(
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(
                _expanded
                    ? AppLocalizations.of(context)!.show_less
                    : AppLocalizations.of(context)!.show_more,
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Lists preview — horizontal scroll of ListCards
// ---------------------------------------------------------------------------

class _ListsPreview extends ConsumerWidget {
  final String handle;
  final String? showBlocked;

  const _ListsPreview({required this.handle, this.showBlocked});

  /// The height of a mini [ListCard], which grows with its two lines of text.
  static double _cardHeight(BuildContext context) {
    const fontSizes = 14.0 + 12.0;
    const lineHeight = 1.5;
    final scaled = MediaQuery.textScalerOf(context).scale(fontSizes);
    return 170 + math.max(0, scaled - fontSizes) * lineHeight;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listsAsync = ref.watch(
      profileListsProvider(handle, showBlocked: showBlocked),
    );

    // A reload that fails leaves the lists on screen.
    final shown = listsAsync.keepingValueOnError;

    // Lists are network-only and already hide themselves when empty, so
    // offline they hide too rather than surfacing a raw error block.
    if (shown.hasError && !ref.watch(onlineStatusProvider)) {
      return const SizedBox.shrink();
    }

    return AsyncLoader<ProfileListsState>(
      asyncValue: shown,
      mockData: ProfileListsState.mock(),
      builder: (state) {
        final lists = state.lists;
        if (lists.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                AppLocalizations.of(context)!.list(2),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(
                height: _cardHeight(context),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: lists.length,
                  separatorBuilder: (context, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) => ListCard(
                    list: lists[index],
                    mini: true,
                    onListSelect: () =>
                        context.push('/list/${lists[index].id}'),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Feed section — skeleton on initial load, list of FeedItemCards when ready
// ---------------------------------------------------------------------------

class _FeedSection extends ConsumerWidget {
  final String handle;
  final Actor actor;
  final bool isOwn;
  final String? showBlocked;

  const _FeedSection({
    required this.handle,
    required this.actor,
    required this.isOwn,
    this.showBlocked,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feedAsync = ref.watch(
      profileFeedProvider(handle, showBlocked: showBlocked),
    );

    // A reload that fails leaves the feed on screen.
    final shown = feedAsync.keepingValueOnError;

    // The feed is network-only. Offline, keep the heading and say why it's
    // missing — silently dropping it makes the profile look empty rather than
    // degraded — but never surface the raw error block.
    if (shown.hasError && !ref.watch(onlineStatusProvider)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _FeedHeading(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(
              AppLocalizations.of(context)!.offline_profile_body,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
    }

    return AsyncLoader<ProfileFeedState>(
      asyncValue: shown,
      mockData: ProfileFeedState.mock(),
      builder: (state) {
        final loading = shown.isLoading;
        if (state.items.isEmpty && !loading) {
          return _FeedEmptyState(
            isOwn: isOwn,
            username: actor.preferredUsername,
          );
        }
        // An already-empty feed being pull-to-refreshed hands us its previous
        // (empty) value while loading; show the skeleton items instead, so a
        // refresh looks like the first load and never flashes the empty state.
        final items = state.items.isEmpty
            ? ProfileFeedState.mock().items
            : state.items;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _FeedHeading(),
            ...items.map(
              (item) => FeedItemCard(item: item, profileActor: actor),
            ),
            // Gated on the fetch actually being in flight, never on `hasMore`
            // alone -- the spinner's ticker schedules a frame every vsync for
            // as long as it is mounted, and this sliver builds eagerly, so a
            // `hasMore` gate kept an idle screen rendering forever.
            //
            // Not `feedAsync.isLoading` either: `loadNextPage` deliberately
            // stays in AsyncData for the whole fetch, so that flag is false
            // throughout and the spinner would never appear at all.
            if (state.isLoadingMore)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              ),
          ],
        );
      },
    );
  }
}

class _FeedHeading extends StatelessWidget {
  const _FeedHeading();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(
        AppLocalizations.of(context)!.feed,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
    );
  }
}

/// Shown under the Feed heading once the feed has loaded with zero items.
///
/// Mirrors the web profile (profile/[handle]/+page.svelte): another user's
/// profile says they have no activity yet, while your own profile gets a
/// New Trail call to action, since that is the one thing that fills it. The
/// button goes where the bottom-bar FAB goes, so both behave identically.
class _FeedEmptyState extends StatelessWidget {
  final bool isOwn;
  final String username;

  const _FeedEmptyState({required this.isOwn, required this.username});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _FeedHeading(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isOwn
                    ? l10n.profile_feed_empty_own
                    : l10n.profile_feed_empty_other(username),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (isOwn) ...[
                const SizedBox(height: 12),
                WandererButton(
                  primary: false,
                  onPressed: () => context.pushReplacement('/trail/create'),
                  child: Text(l10n.new_trail),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Stats row — follower/following counts and follow button
// ---------------------------------------------------------------------------

class _StatsRow extends StatelessWidget {
  final Actor actor;
  final bool isOwn;
  final bool showFollow;
  final String? handle;
  const _StatsRow({
    required this.actor,
    required this.isOwn,
    required this.showFollow,
    required this.handle,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: _CardRow(
        cards: [
          _CountCard(
            icon: FontAwesomeIcons.userGroup,
            label: l.followers,
            count: actor.followerCount,
            onTap: handle != null
                ? () => context.push('/profile/$handle/followers')
                : null,
          ),
          _CountCard(
            icon: FontAwesomeIcons.userCheck,
            label: l.following,
            count: actor.followingCount,
            onTap: handle != null
                ? () => context.push('/profile/$handle/following')
                : null,
          ),
        ],
        button: !isOwn && showFollow
            ? _FollowButton(profileActorId: actor.id)
            : null,
        // Either label can show, so following does not move the button.
        buttonLabels: [l.follow, l.following],
      ),
    );
  }
}

/// The width [text] needs without breaking inside a word.
double _wordWidth(BuildContext context, String text, TextStyle? style) {
  if (MediaQuery.boldTextOf(context)) {
    style = style?.copyWith(fontWeight: FontWeight.bold);
  }
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.minIntrinsicWidth;
  painter.dispose();
  return width.ceilToDouble();
}

/// Two count cards and an optional button side by side. Where a label would
/// not fit, the button moves below the cards, and then the cards stack too.
class _CardRow extends StatelessWidget {
  final List<_CountCard> cards;
  final Widget? button;
  final List<String> buttonLabels;
  const _CardRow({
    required this.cards,
    this.button,
    this.buttonLabels = const [],
  });

  static const _gap = 8.0;
  static const _minButtonWidth = 100.0;

  /// The margin of the cards, which the button follows at the edge.
  static const _cardMargin = 4.0;

  /// The padding inside a [WandererButton].
  static const _buttonPadding = 32.0;

  @override
  Widget build(BuildContext context) {
    final button = this.button;
    final cardWidth = cards
        .map((card) => card.minWidth(context))
        .reduce(math.max);
    final buttonWidth = buttonLabels
        .map(
          (label) =>
              _wordWidth(
                context,
                label,
                Theme.of(context).textTheme.labelLarge,
              ) +
              _buttonPadding +
              _cardMargin,
        )
        .fold(_minButtonWidth, math.max);

    return LayoutBuilder(
      builder: (context, constraints) {
        final cardsWidth = cardWidth * 2 + _gap;
        final cardsFit = cardsWidth <= constraints.maxWidth;
        final buttonFits =
            cardsWidth + _gap + buttonWidth <= constraints.maxWidth;

        final cardRow = cardsFit
            ? Row(
                children: [
                  Expanded(child: cards[0]),
                  const SizedBox(width: _gap),
                  Expanded(child: cards[1]),
                  if (button != null && buttonFits) ...[
                    const SizedBox(width: _gap),
                    SizedBox(
                      width: buttonWidth,
                      child: Padding(
                        padding: const EdgeInsets.only(right: _cardMargin),
                        child: button,
                      ),
                    ),
                  ],
                ],
              )
            : Column(children: cards);
        if (button == null || buttonFits) return cardRow;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            cardRow,
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: _cardMargin),
              child: button,
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Counts row — trail count card + list count card
// ---------------------------------------------------------------------------

class _CountsRow extends ConsumerWidget {
  final String actorId;
  final String handle;

  /// Handed to the trail and list screens so they show a blocked user's items
  /// the viewer chose to see.
  final String? showBlocked;
  const _CountsRow({
    required this.handle,
    required this.actorId,
    this.showBlocked,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final counts = ref.watch(profileCountsProvider(actorId)).value;
    // Counts are network-only. Offline they never resolve, so surface a dash
    // instead of a skeleton that would shimmer indefinitely.
    final unavailable = !ref.watch(onlineStatusProvider) && counts == null;

    // The trail card is the one count this device can still answer while
    // offline: unsynced captures plus downloaded trails, i.e. exactly what
    // `/profile/<handle>/trails` renders offline. Null for another hiker's
    // handle, which keeps the dash. Labelled so the number is not mistaken
    // for the (larger) server-side total.
    final localTrailCount = unavailable
        ? ref.watch(profileLocalTrailCountProvider(handle))
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: _CardRow(
        cards: [
          _CountCard(
            icon: FontAwesomeIcons.route,
            label: localTrailCount != null
                ? l10n.trails_on_device
                : l10n.trail(2),
            count: localTrailCount ?? counts?.trailCount,
            unavailable: unavailable && localTrailCount == null,
            onTap: () =>
                context.push('/profile/$handle/trails', extra: showBlocked),
          ),
          _CountCard(
            icon: FontAwesomeIcons.layerGroup,
            label: l10n.list(2),
            count: counts?.listCount,
            unavailable: unavailable,
            onTap: () =>
                context.push('/profile/$handle/lists', extra: showBlocked),
          ),
        ],
      ),
    );
  }
}

class _CountCard extends StatelessWidget {
  final FaIconData icon;
  final String label;
  final int? count;
  final VoidCallback? onTap;

  /// When true the count is known to be unobtainable (offline) rather than
  /// merely in flight, so render a placeholder instead of a skeleton.
  final bool unavailable;

  const _CountCard({
    required this.icon,
    required this.label,
    required this.count,
    required this.onTap,
    this.unavailable = false,
  });

  static const _labelStyle = TextStyle(fontSize: 12);
  static const _countStyle = TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w700,
  );
  static const _padding = 12.0;
  static const _iconSize = 16.0;
  static const _iconGap = 8.0;

  /// The margin and border of the card.
  static const _frame = 10.0;

  String get _countText => count == null && unavailable ? '—' : '$count';

  /// The least width at which no word of the card breaks.
  double minWidth(BuildContext context) {
    final base = Theme.of(context).textTheme.bodyMedium;
    // The widest glyphs are a quarter wider than their size.
    const icon = _iconSize * 1.25;
    return _frame +
        _padding * 2 +
        icon +
        _iconGap +
        math.max(
          _wordWidth(context, label, base?.merge(_labelStyle)),
          _wordWidth(context, _countText, base?.merge(_countStyle)),
        );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.outline),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: _padding,
            vertical: 14,
          ),
          child: Row(
            children: [
              FaIcon(icon, size: _iconSize),
              const SizedBox(width: _iconGap),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: _labelStyle.copyWith(
                        color: Theme.of(context).colorScheme.onSurface
                            .withValues(alpha: 0.6),
                      ),
                    ),
                    Skeletonizer(
                      enabled: count == null && !unavailable,
                      child: Text(_countText, style: _countStyle),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Follow button — drives followProvider for remote profiles
// ---------------------------------------------------------------------------

class _FollowButton extends ConsumerWidget {
  final String profileActorId;

  const _FollowButton({required this.profileActorId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followAsync = ref.watch(followProvider(profileActorId));

    return followAsync.keepingValueOnError.when(
      data: (followState) {
        return WandererButton(
          primary: !followState.isFollowing,
          secondary: followState.isFollowing,
          loading: followState.isLoading,
          onPressed: followState.isLoading
              ? () {}
              : () =>
                    ref.read(followProvider(profileActorId).notifier).toggle(),
          child: Text(
            followState.isFollowing
                ? AppLocalizations.of(context)!.following
                : AppLocalizations.of(context)!.follow,
          ),
        );
      },
      loading: () =>
          WandererButton(primary: true, disabled: true, loading: true),
      error: (err, _) => const SizedBox.shrink(),
    );
  }
}
