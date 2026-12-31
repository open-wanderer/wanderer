import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/user_html.dart';
import 'package:wanderer/components/base/wanderer_button.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/base/wanderer_offline_state.dart';
import 'package:wanderer/components/notification/unread_badge.dart';
import 'package:wanderer/components/profile/timeline_post.dart';
import 'package:wanderer/components/profile/timeline_spine.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/feed_item.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/notification/unread_notifications_provider.dart';
import 'package:wanderer/provider/online_status_provider.dart';
import 'package:wanderer/provider/paged_load_more.dart';
import 'package:wanderer/provider/profile/follow_provider.dart';
import 'package:wanderer/provider/profile/profile_counts_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/profile/profile_local_trail_count_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/timeline.dart';

class ProfileScreen extends ConsumerStatefulWidget {
  final String? handle;
  const ProfileScreen({super.key, this.handle});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  late final ScrollController _scrollController;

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
    if (isOwn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _recountNotifications();
      });
    }
  }

  void _recountNotifications() {
    final actorId = ref.read(authProvider).value?.actorId;
    if (actorId != null) ref.invalidate(unreadNotificationsProvider(actorId));
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.positions.length != 1) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    if (pos.extentAfter >= kPagedPrefetchExtent) return;
    final h = _handle;
    if (h == null) return;
    final feed = ref.read(profileFeedProvider(h));
    final state = feed.value;
    if (state != null &&
        state.hasMore &&
        !state.loadMoreFailed &&
        !feed.isLoading) {
      ref.read(profileFeedProvider(h).notifier).loadNextPage();
    }
  }

  @override
  Widget build(BuildContext context) {
    final actorAsync = widget.handle != null
        ? ref.watch(profileProvider(widget.handle!))
        : ref.watch(ownProfileProvider);

    // Own-profile offline resilience lives in `ownProfileProvider`, which
    // falls back to the actor cached on UserEntity — so the data branch below
    // renders the real profile layout offline and only the network-bound
    // sections (counts, timeline) degrade. The error branch is reached
    // solely when there is no cached actor at all (a pre-upgrade install that
    // has not completed an auth refresh yet); offline, that still needs to
    // keep the settings gear reachable.
    return Scaffold(
      body: actorAsync.when(
        data: (actor) => _buildProfile(actor),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: isOwn ? _buildOwnProfileError : _buildRemoteProfileError,
      ),
    );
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
  Widget _buildRemoteProfileError(Object err, StackTrace? stack) =>
      WandererError(err: err, stack: stack);

  Widget _buildProfile(Actor actor) {
    final h = _handle;
    final remoteHandle = isOwn || actor.isLocal ? null : _fullHandle(actor);

    // A page can be too short to scroll, or hold no post the viewer may see.
    // No scroll event would then ask for the next one.
    if (h != null) {
      ref.listen(profileFeedProvider(h), (_, next) {
        if (next.value?.hasMore != true) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onScroll();
        });
      });
    }

    return RefreshIndicator(
      color: Theme.of(context).colorScheme.onSurface,
      onRefresh: () async {
        if (widget.handle != null) {
          ref.invalidate(profileProvider(widget.handle!));
        } else {
          ref.invalidate(ownProfileProvider);
          _recountNotifications();
        }
        ref.invalidate(profileCountsProvider);
        if (h != null) {
          ref.invalidate(profileFeedProvider(h));
          // Recomputed from the store rather than fetched, so nothing else
          // pushes it: a capture saved since this screen was built only shows
          // up on an explicit refresh.
          ref.invalidate(profileLocalTrailCountProvider(h));
        }
      },
      child: CustomScrollView(
        controller: _scrollController,
        // So that a short profile can still be pulled to refresh.
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          _ProfileHeader(
            actor: actor,
            isOwn: isOwn,
            actions: _actionButtons(actor),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverList.list(
              children: [
                if (h != null) ...[
                  const SizedBox(height: 10),
                  _Counts(actor: actor, handle: h, remoteHandle: remoteHandle),
                ],
                if (!isOwn) ...[
                  const SizedBox(height: 8),
                  _FollowButton(profileActorId: actor.id),
                ],
                const SizedBox(height: 16),
                _BioSection(actor: actor, isOwn: isOwn),
                if (isOwn) ...[
                  const SizedBox(height: 4),
                  const _StatisticsButton(),
                ],
                Padding(
                  padding: EdgeInsets.only(top: isOwn ? 4 : 20, bottom: 20),
                  child: const Divider(height: 1),
                ),
                const _TimelineHeading(),
              ],
            ),
          ),
          if (h != null)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: _Timeline(
                handle: h,
                actor: actor,
                isOwn: isOwn,
                remoteHandle: remoteHandle,
              ),
            ),

          // Bottom padding -- inside the shell's `extendBody` Scaffold the
          // bottom inset is the nav bar's full height, which overlaps the page.
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 24),
          ),
        ],
      ),
    );
  }

  List<Widget> _actionButtons(Actor actor) {
    if (isOwn) {
      return [
        IconButton(
          icon: const UnreadBadge(
            offset: Offset(10, -8),
            child: FaIcon(FontAwesomeIcons.solidBell, size: 16),
          ),
          tooltip: AppLocalizations.of(context)!.notifications,
          onPressed: () => context.push('/notifications'),
        ),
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
      return [SizedBox.shrink()];
    }
  }
}

String _fullHandle(Actor actor) {
  final domain = actor.domain;
  final suffix = domain == null || domain.isEmpty ? '' : '@$domain';
  return '@${actor.preferredUsername}$suffix';
}

// ---------------------------------------------------------------------------
// Header — avatar, name and handle that move into the app bar while scrolling
// ---------------------------------------------------------------------------

/// The app bar with the identity below it. The scroll offset drives the
/// transition, so it follows the finger in both directions.
class _ProfileHeader extends StatelessWidget {
  final Actor actor;
  final bool isOwn;
  final List<Widget> actions;

  const _ProfileHeader({
    required this.actor,
    required this.isOwn,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final layout = _IdentityLayout(
          context,
          actor: actor,
          width: constraints.crossAxisExtent,
          hasLeading: ModalRoute.of(context)?.impliesAppBarDismissal ?? false,
          actionsWidth: isOwn ? 3 * kMinInteractiveDimension : _pageInset,
        );
        return SliverAppBar(
          pinned: true,
          surfaceTintColor: surface,
          expandedHeight: kToolbarHeight + layout.height,
          flexibleSpace: _Identity(actor: actor, layout: layout),
          actions: actions,
        );
      },
    );
  }
}

const _pageInset = 16.0;

/// A text of the identity: how it is laid out on the page, and how far it
/// shrinks on its way into the app bar.
class _IdentityText {
  final String text;
  final TextStyle style;
  final TextScaler scaler;
  final double width;

  /// Scale in the app bar relative to the page.
  final double endScale;

  late final double height;
  late final double lineHeight;

  /// Whether the text takes one line on the page and also fits the app bar.
  /// Otherwise the bar shows a shortened version.
  late final bool fits;

  _IdentityText(
    this.text, {
    required this.style,
    required this.scaler,
    required this.width,
    required double endFontSize,
    required this.endWidth,
  }) : endScale =
           scaler.clamp(maxScaleFactor: 1.1).scale(endFontSize) /
           scaler.scale(style.fontSize!) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout(maxWidth: width);
    height = painter.height;
    lineHeight = painter.preferredLineHeight;
    fits =
        painter.computeLineMetrics().length == 1 &&
        painter.width * endScale <= endWidth;
    painter.dispose();
  }

  /// The width left for it in the app bar.
  final double endWidth;
}

/// Sizes and positions of the identity at both ends of the transition. The
/// app bar has to know the height before it lays out its content.
class _IdentityLayout {
  static const avatarRadius = 32.0;
  static const endAvatarRadius = 16.0;
  static const _gap = 16.0;
  static const _lineGap = 2.0;

  late final _IdentityText name;
  late final _IdentityText handle;
  late final _IdentityText joined;

  late final double height;
  late final double endLeft;

  double get textLeft => _pageInset + 2 * avatarRadius + _gap;
  double get endTextLeft => endLeft + 2 * endAvatarRadius + _gap;

  // Vertical positions, measured from the top of the toolbar.
  double get avatarTop => kToolbarHeight + height / 2 - avatarRadius;
  double get endAvatarTop => kToolbarHeight / 2 - endAvatarRadius;
  double get nameTop => kToolbarHeight + (height - _textHeight) / 2;
  double get handleTop => nameTop + name.height + _lineGap;
  double get joinedTop => handleTop + handle.height + _lineGap;
  double get endNameTop =>
      (kToolbarHeight -
          name.lineHeight * name.endScale -
          handle.lineHeight * handle.endScale) /
      2;
  double get endHandleTop => endNameTop + name.lineHeight * name.endScale;

  double get _textHeight =>
      name.height + handle.height + joined.height + 2 * _lineGap;

  _IdentityLayout(
    BuildContext context, {
    required Actor actor,
    required double width,
    required bool hasLeading,
    required double actionsWidth,
  }) {
    final locale = Localizations.localeOf(context).toString();
    final joinedDate = DateFormat.yMMMM(locale).format(actor.created);
    final scaler = MediaQuery.textScalerOf(context);
    final base = Theme.of(context).textTheme.bodyMedium!;
    final muted = base.copyWith(
      fontSize: 14,
      color: timelineMutedColor(context),
    );

    endLeft = hasLeading ? kToolbarHeight : _pageInset;

    _IdentityText text(String text, TextStyle style, double endFontSize) =>
        _IdentityText(
          text,
          // `Text` applies the system's bold setting by itself; the
          // measurement has to include it too.
          style: MediaQuery.boldTextOf(context)
              ? style.copyWith(fontWeight: FontWeight.bold)
              : style,
          scaler: scaler,
          width: math.max(0, width - textLeft - _pageInset),
          endFontSize: endFontSize,
          endWidth: math.max(0, width - endTextLeft - actionsWidth),
        );

    name = text(
      actor.username,
      base.copyWith(fontSize: 24, height: 1.15, fontWeight: FontWeight.w700),
      16,
    );
    handle = text(_fullHandle(actor), muted, 12);
    joined = text(
      '${AppLocalizations.of(context)!.joined} $joinedDate',
      muted,
      14,
    );
    height = math.max(2 * avatarRadius, _textHeight);
  }
}

class _Identity extends StatelessWidget {
  final Actor actor;
  final _IdentityLayout layout;

  const _Identity({required this.actor, required this.layout});

  @override
  Widget build(BuildContext context) {
    final settings = context
        .dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>()!;
    final scrolled = settings.maxExtent - settings.currentExtent;
    // 0 on the page, 1 in the app bar.
    final t = (scrolled / layout.height).clamp(0.0, 1.0);
    final top = MediaQuery.paddingOf(context).top;

    Offset at(double left, double y, double endLeft, double endY) =>
        Offset(lerpDouble(left, endLeft, t)!, top + lerpDouble(y, endY, t)!);

    final joinedOpacity = (1 - t * 2.5).clamp(0.0, 1.0);

    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        _moved(
          at(_pageInset, layout.avatarTop, layout.endLeft, layout.endAvatarTop),
          scale: lerpDouble(
            1,
            _IdentityLayout.endAvatarRadius / _IdentityLayout.avatarRadius,
            t,
          )!,
          child: ActorAvatar.fromActor(
            actor: actor,
            radius: _IdentityLayout.avatarRadius,
          ),
        ),
        _text(
          layout.name,
          at(
            layout.textLeft,
            layout.nameTop,
            layout.endTextLeft,
            layout.endNameTop,
          ),
          t,
          header: true,
        ),
        _text(
          layout.handle,
          at(
            layout.textLeft,
            layout.handleTop,
            layout.endTextLeft,
            layout.endHandleTop,
          ),
          t,
        ),
        // Has no place in the app bar: scrolls along and fades out.
        _moved(
          Offset(layout.textLeft, top + layout.joinedTop - scrolled),
          child: Opacity(
            opacity: joinedOpacity,
            child: SizedBox(
              width: layout.joined.width,
              child: Text(layout.joined.text, style: layout.joined.style),
            ),
          ),
        ),
      ],
    );
  }

  Widget _moved(Offset offset, {double scale = 1, required Widget child}) =>
      Positioned(
        left: offset.dx,
        top: offset.dy,
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.topLeft,
          child: child,
        ),
      );

  Widget _text(
    _IdentityText text,
    Offset offset,
    double t, {
    bool header = false,
  }) {
    final full = SizedBox(
      width: text.width,
      child: Text(text.text, style: text.style),
    );
    // Both versions share position and scale, so their first line lines up
    // while one fades into the other.
    final shortened = ((t - 0.3) / 0.4).clamp(0.0, 1.0);
    return _moved(
      offset,
      scale: lerpDouble(1, text.endScale, t)!,
      child: Semantics(
        header: header,
        label: text.text,
        excludeSemantics: true,
        child: text.fits
            ? full
            : Stack(
                children: [
                  Opacity(opacity: 1 - shortened, child: full),
                  Opacity(
                    opacity: shortened,
                    child: SizedBox(
                      width: text.endWidth / text.endScale,
                      child: Text(
                        text.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.style,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Bio section — show more / show less expand/collapse
// ---------------------------------------------------------------------------

class _BioSection extends StatefulWidget {
  final Actor actor;
  final bool isOwn;

  const _BioSection({required this.actor, required this.isOwn});

  @override
  State<_BioSection> createState() => _BioSectionState();
}

class _BioSectionState extends State<_BioSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final summary = widget.actor.summary;
    final l10n = AppLocalizations.of(context)!;
    final heading = Semantics(
      header: true,
      child: Text(
        l10n.profile_about,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    );
    if (summary == null || isBlankHtml(summary)) {
      // Styled like _EmptyTimeline; your own profile gets a way to fill it.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading,
          const SizedBox(height: 4),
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
      );
    }

    const bioMaxLength = 150;
    final preview = formatHtmlAsTextPreview(summary, bioMaxLength);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading,
        if (preview.truncated && !_expanded)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${preview.text}…',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          )
        else
          // Html insets its body by default, which would break the left edge.
          UserHtml(
            data: summary,
            author: widget.actor,
            style: {
              'body': Style(margin: Margins.zero, padding: HtmlPaddings.zero),
              'p': Style(margin: Margins.symmetric(vertical: 4)),
            },
          ),
        if (preview.truncated)
          TextButton(
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              alignment: Alignment.centerLeft,
            ),
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Text(_expanded ? l10n.show_less : l10n.show_more),
          ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Timeline — skeleton on initial load, then the posts grouped by day
// ---------------------------------------------------------------------------

class _TimelineHeading extends StatelessWidget {
  const _TimelineHeading();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Semantics(
        header: true,
        child: Text(
          AppLocalizations.of(context)!.timeline,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}

/// The posts of a profile, as a sliver that builds only those near the screen.
class _Timeline extends ConsumerWidget {
  final String handle;
  final Actor actor;
  final bool isOwn;
  final String? remoteHandle;

  const _Timeline({
    required this.handle,
    required this.actor,
    required this.isOwn,
    required this.remoteHandle,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(profileFeedProvider(handle));
    final state = feed.value;

    // A reload that fails leaves the posts on screen.
    if (state == null && feed.hasError) {
      // The timeline is network-only. Offline, say why it's missing --
      // silently dropping it makes the profile look empty rather than
      // degraded -- but never surface the raw error block.
      return SliverToBoxAdapter(
        child: ref.watch(onlineStatusProvider)
            ? WandererError(err: feed.error!)
            : Text(
                AppLocalizations.of(context)!.offline_profile_body,
                style: Theme.of(context).textTheme.bodySmall,
              ),
      );
    }

    if (state == null ||
        state.items.isEmpty &&
            !state.loadMoreFailed &&
            (feed.isLoading || state.hasMore)) {
      return SliverToBoxAdapter(
        child: _TimelineSkeleton(actor: actor, count: 3),
      );
    }

    if (state.items.isEmpty && !state.loadMoreFailed) {
      return SliverToBoxAdapter(
        child: _EmptyTimeline(isOwn: isOwn, username: actor.preferredUsername),
      );
    }

    final rows = timelineRows(state.items);
    return SliverList.builder(
      itemCount: rows.length + 1,
      itemBuilder: (context, index) {
        if (index == rows.length) {
          return _TimelineEnd(
            state: state,
            actor: actor,
            onRetry: () =>
                ref.read(profileFeedProvider(handle).notifier).loadNextPage(),
          );
        }
        return switch (rows[index]) {
          TimelineDay(:final day) => TimelineDayRow(
            key: ValueKey(day),
            day: day,
            isFirst: index == 0,
          ),
          TimelinePost(:final item) => TimelinePostRow(
            key: ValueKey(item.id),
            item: item,
            profileActor: actor,
            remoteHandle: remoteHandle,
          ),
        };
      },
    );
  }
}

class _TimelineSkeleton extends StatelessWidget {
  final Actor actor;
  final int count;
  const _TimelineSkeleton({required this.actor, required this.count});

  @override
  Widget build(BuildContext context) {
    return Skeletonizer(
      child: Column(
        children: [
          for (var i = 0; i < count; i++)
            TimelinePostRow(item: FeedItem.mock(), profileActor: actor),
        ],
      ),
    );
  }
}

/// What follows the last loaded post: the next ones on their way, a retry
/// when they failed to load, or the end of the timeline.
class _TimelineEnd extends StatelessWidget {
  final ProfileFeedState state;
  final Actor actor;
  final VoidCallback onRetry;

  const _TimelineEnd({
    required this.state,
    required this.actor,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // Gated on the fetch actually being in flight, never on `hasMore` alone --
    // the shimmer's ticker schedules a frame every vsync for as long as it is
    // mounted. Not on the provider's `isLoading` either: `loadNextPage`
    // deliberately stays in AsyncData for the whole fetch.
    if (state.isLoadingMore) return _TimelineSkeleton(actor: actor, count: 1);

    if (state.loadMoreFailed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.timeline_load_more_failed,
            style: TextStyle(fontSize: 14, color: timelineMutedColor(context)),
          ),
          const SizedBox(height: 8),
          WandererButton(
            secondary: true,
            onPressed: onRetry,
            child: Text(l10n.offline_try_again),
          ),
        ],
      );
    }

    if (state.hasMore) return const SizedBox(height: 48);

    return TimelineSpineRow(
      isLast: true,
      node: const TimelineNode(
        icon: FontAwesomeIcons.flagCheckered,
        isEnd: true,
      ),
      child: Text(
        l10n.timeline_end,
        style: TextStyle(fontSize: 14, color: timelineMutedColor(context)),
      ),
    );
  }
}

/// Shown under the Timeline heading once it has loaded without any post.
///
/// Mirrors the web profile (profile/[handle]/+page.svelte): another user's
/// profile says they have no activity yet, while your own profile gets a
/// New Trail call to action, since that is the one thing that fills it. The
/// button goes where the bottom-bar FAB goes, so both behave identically.
class _EmptyTimeline extends StatelessWidget {
  final bool isOwn;
  final String username;

  const _EmptyTimeline({required this.isOwn, required this.username});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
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
    );
  }
}

// ---------------------------------------------------------------------------
// Counts — followers, following, trails and lists
// ---------------------------------------------------------------------------

class _Counts extends ConsumerWidget {
  final Actor actor;
  final String handle;
  final String? remoteHandle;

  const _Counts({
    required this.actor,
    required this.handle,
    required this.remoteHandle,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final countsAsync = ref.watch(
      profileCountsProvider(actor.id, remoteHandle: remoteHandle),
    );
    final counts = countsAsync.value;
    final offline = !ref.watch(onlineStatusProvider);
    // Counts are network-only. When they cannot be had, surface a dash
    // instead of a skeleton that would shimmer indefinitely.
    final unavailable = counts == null && (offline || countsAsync.hasError);

    // The trail count is the one this device can still answer while offline:
    // unsynced captures plus downloaded trails, i.e. exactly what
    // `/profile/<handle>/trails` renders offline. Null for another hiker's
    // handle, which keeps the dash. Labelled so the number is not mistaken
    // for the (larger) server-side total.
    final localTrailCount = offline && counts == null
        ? ref.watch(profileLocalTrailCountProvider(handle))
        : null;

    // Wraps where the labels do not fit side by side.
    return Wrap(
      spacing: 24,
      children: [
        _Count(
          label: l10n.followers,
          count: actor.followerCount,
          unavailable: true,
          onTap: () => context.push('/profile/$handle/followers'),
        ),
        _Count(
          label: l10n.following,
          count: actor.followingCount,
          unavailable: true,
          onTap: () => context.push('/profile/$handle/following'),
        ),
        _Count(
          label: localTrailCount != null
              ? l10n.trails_on_device
              : l10n.trail(2),
          count: localTrailCount ?? counts?.trailCount,
          unavailable: unavailable,
          onTap: () => context.push('/profile/$handle/trails'),
        ),
        _Count(
          label: l10n.list(2),
          count: counts?.listCount,
          unavailable: unavailable,
          onTap: () => context.push('/profile/$handle/lists'),
        ),
      ],
    );
  }
}

class _StatisticsButton extends StatelessWidget {
  const _StatisticsButton();

  @override
  Widget build(BuildContext context) {
    return ListTile(
      // In line with the rest of the profile, which has its own padding.
      contentPadding: EdgeInsets.zero,
      leading: const FaIcon(FontAwesomeIcons.chartSimple, size: 18),
      title: Text(AppLocalizations.of(context)!.statistics),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push('/profile/statistics'),
    );
  }
}

/// A number above its label that opens what it counts.
class _Count extends StatelessWidget {
  final String label;
  final int? count;
  final VoidCallback onTap;

  /// Whether a missing [count] is known to be unobtainable rather than still
  /// on its way: shows a dash instead of a skeleton.
  final bool unavailable;

  const _Count({
    required this.label,
    required this.count,
    required this.onTap,
    required this.unavailable,
  });

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Skeletonizer(
                  enabled: count == null && !unavailable,
                  child: Text(
                    count == null ? (unavailable ? '—' : '000') : '$count',
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    color: timelineMutedColor(context),
                    decoration: TextDecoration.underline,
                    decorationColor: timelineLineColor(context),
                  ),
                ),
              ],
            ),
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

    return followAsync.when(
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
