import 'dart:async';

import 'package:wanderer/components/map/map_ui_controls.dart';
import 'package:duration/duration.dart';
import 'package:flutter/material.dart';
import 'package:flutter_html/flutter_html.dart' as html;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre/maplibre.dart' as ml;
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/async_loader.dart';
import 'package:wanderer/components/base/trail_collection_map.dart';
import 'package:wanderer/components/base/wanderer_attribution.dart';
import 'package:wanderer/components/base/wanderer_error.dart';
import 'package:wanderer/components/moderation/blocked_content_state.dart';
import 'package:wanderer/components/moderation/blocked_notice.dart';
import 'package:wanderer/components/moderation/blocked_reveal_bar.dart';
import 'package:wanderer/components/moderation/content_actions_menu.dart';
import 'package:wanderer/components/moderation/unavailable_content.dart';
import 'package:wanderer/components/map/trail_layer.dart'
    show TrailLayer, trailPolylineLayers;
import 'package:wanderer/components/trail/stat_chip.dart';
import 'package:wanderer/components/trail/trail_list_item.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/report.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/models/viewer_block.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/moderation/content_refresh_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/image_cache.dart';
import 'package:wanderer/util/map/reliable_fit_bounds.dart';
import 'package:wanderer/util/moderation/blocked_content.dart';
import 'package:collection/collection.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/provider/trail/category_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/components/category/category_icon.dart';
import 'package:wanderer/util/geo/polyline.dart';

class ListDetailScreen extends ConsumerStatefulWidget {
  final String id;
  const ListDetailScreen({super.key, required this.id});

  @override
  ConsumerState<ListDetailScreen> createState() => _ListDetailScreenState();
}

class _ListDetailScreenState extends ConsumerState<ListDetailScreen>
    with BlockedContentState {
  late final ScrollController _scrollController = ScrollController();
  double _appBarOpacity = 0.0;

  /// The list as the server returned it for a blocked author the viewer chose
  /// to see. It stands in for the provider's list until the reveal ends.
  WandererList? _revealedList;

  /// Counts the loads of [_revealedList], so only the latest answer lands.
  int _revealedLoad = 0;

  /// Whether a refresh came while the revealed list was still loading.
  bool _reloadAfterReveal = false;

  /// The block made from this screen's menu, until a later load shows there
  /// is none.
  ({String authorId, ViewerBlock block})? _madeHere;

  /// The block lifted from this screen. The record still names it until the
  /// next load, and the screen no longer shows it as blocked.
  String? _liftedBlockId;

  /// Whether focus goes to the notice once a load shows the block, after a
  /// block that came with no block to show at once.
  bool _focusNoticeOnAnswer = false;

  @override
  void clearRevealed() {
    _revealedList = null;
    _revealedLoad++;
    _reloadAfterReveal = false;
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    ref.listenManual(contentRefreshProvider, (_, _) => _reloadRevealed());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.hasClients) {
      const maxScrollDistance = 128.0;
      final newOpacity = (_scrollController.offset / maxScrollDistance).clamp(
        0.0,
        1.0,
      );
      if (newOpacity != _appBarOpacity) {
        setState(() => _appBarOpacity = newOpacity);
      }
    }
  }

  /// Fetches the revealed list again on a refresh. No provider holds it, so it
  /// would otherwise stay as it was when it was revealed. The list on screen
  /// stays until the answer replaces it, and also when the request fails.
  Future<void> _reloadRevealed() async {
    final actorId = revealTargetId;
    if (actorId == null) return;
    if (isRevealing) {
      _reloadAfterReveal = true;
      return;
    }
    final load = ++_revealedLoad;
    final WandererList list;
    try {
      list = await fetchList(
        ref.read(apiProvider),
        widget.id,
        showBlocked: actorId,
      );
    } catch (_) {
      return;
    }
    if (!mounted || load != _revealedLoad) return;
    setState(() => _revealedList = list);
  }

  void _onRevealedLoaded(WandererList list) {
    _revealedList = list;
    if (!_reloadAfterReveal) return;
    _reloadAfterReveal = false;
    // Runs once the reveal has taken effect.
    scheduleMicrotask(() {
      if (mounted) _reloadRevealed();
    });
  }

  void _onList(
    AsyncValue<WandererList>? previous,
    AsyncValue<WandererList> next,
  ) {
    // A load that replaces the list holds the old one as data meanwhile.
    if (next is! AsyncData<WandererList> || next.isLoading) return;
    final list = next.value;
    final made = _madeHere;
    if (made != null &&
        made.authorId == list.summaryAuthorActorId &&
        list.viewerBlock == null) {
      setState(() => _madeHere = null);
    }
    endRevealIfUnblocked(list.viewerBlock ?? _madeHere?.block);
    if (_focusNoticeOnAnswer && list.viewerBlock != null) {
      _focusNoticeOnAnswer = false;
      focusNotice();
    }
  }

  /// The block that covers the author of [list] as far as this screen knows:
  /// the one the record names or the one made from this screen, less one that
  /// was lifted from it.
  ViewerBlock? _blockOf(WandererList list) {
    final made = _madeHere;
    final block =
        list.viewerBlock ??
        (made != null && made.authorId == list.summaryAuthorActorId
            ? made.block
            : null);
    return block != null && block.id == _liftedBlockId ? null : block;
  }

  void _onBlocked(WandererList list, ViewerBlock? block) {
    final authorId = list.summaryAuthorActorId;
    if (block == null || authorId == null) {
      _focusNoticeOnAnswer = true;
      return;
    }
    setState(() {
      _madeHere = (authorId: authorId, block: block);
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

  Future<void> _unblock(
    WandererList list,
    String acct,
    ViewerBlock? block,
  ) async {
    if (block == null) return;
    final done = await unblock(
      actorId: list.summaryAuthorActorId!,
      acct: acct,
      blockId: block.id,
    );
    if (done && mounted) _onUnblocked(block);
  }

  @override
  Widget build(BuildContext context) {
    final listAsync = ref.watch(listProvider(widget.id));
    ref.listen(listProvider(widget.id), _onList);
    final theme = Theme.of(context);

    if (listAsync.hasError && !listAsync.hasValue) {
      if (isSuspendedContent(listAsync.error!)) {
        return UnavailableContentScreen(
          title: AppLocalizations.of(context)!.content_not_available,
        );
      }
      return Scaffold(
        body: WandererError(err: listAsync.error!, stack: listAsync.stackTrace),
      );
    }

    final ownActorId = ref.watch(authProvider.select((a) => a.value?.actorId));
    final shown = _revealedList ?? listAsync.value;
    final block = shown == null ? null : _blockOf(shown);
    final view = shown == null
        ? BlockedView.content
        : blockedViewOf(
            viewerBlock: block,
            authorId: shown.summaryAuthorActorId,
            ownActorId: ownActorId,
            isRevealed: isRevealed,
            isDownloaded: false,
          );
    final author = shown?.expand?.author;

    // Only the body goes through AsyncLoader, as on the trail detail screen:
    // the app bar renders for real so the back button stays live during the
    // fetch instead of being boned into a filled circle.
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        leading: IconButton(
          icon: const BackButtonIcon(),
          onPressed: () => context.pop(),
          style: IconButton.styleFrom(
            backgroundColor: theme.colorScheme.surface.withValues(
              alpha: 1.0 - _appBarOpacity,
            ),
          ),
        ),
        actions: [
          if (author != null)
            ContentActionsMenu(
              author: author,
              reportTarget: shown == null ? null : ReportTarget.list(shown),
              overContent: true,
              viewerBlock: block,
              onBlocked: (made) => _onBlocked(shown!, made),
              onUnblocked: () => _onUnblocked(block),
            ),
        ],
        backgroundColor: theme.colorScheme.surface.withValues(
          alpha: _appBarOpacity,
        ),
        shadowColor: Colors.black.withValues(alpha: _appBarOpacity * 0.15),
        elevation: _appBarOpacity > 0 ? 2 : 0,
        scrolledUnderElevation: 0,
      ),
      body: SingleChildScrollView(
        controller: _scrollController,
        child: switch (view) {
          BlockedView.notice => _notice(shown!, block),
          _ => AsyncLoader<WandererList>(
            // A reload that fails leaves the list on screen. After an unblock
            // the list held was answered without the trails of the author, so
            // the skeleton stands in until the reload lands.
            asyncValue: _revealedList != null
                ? AsyncData(_revealedList!)
                : listAsync.hasError && listAsync.hasValue
                ? AsyncData(listAsync.requireValue)
                : _liftedBlockId != null &&
                      listAsync.value?.viewerBlock?.id == _liftedBlockId
                ? const AsyncLoading<WandererList>()
                : listAsync,
            mockData: WandererList.mock(),
            keepValueWhileLoading: true,
            builder: (list) => _ListHeader(
              list: list,
              headingFocus: headingFocus,
              revealBar: revealedActorId == null || shown == null
                  ? null
                  : BlockedRevealBar(
                      isUnblocking: isUnblocking,
                      onHide: hideAgain,
                      onUnblock: () => _unblock(shown, _acct(shown), block),
                    ),
              onOpenMap: () => context.push(
                '/list/${list.id}/map',
                extra: _revealedList == null ? null : list,
              ),
            ),
          ),
        },
      ),
    );
  }

  String _acct(WandererList list) {
    final author = list.expand?.author;
    return author == null
        ? ''
        : actorHandle(author.preferredUsername, author.domain);
  }

  Widget _notice(WandererList list, ViewerBlock? block) {
    final authorId = list.summaryAuthorActorId!;
    final acct = _acct(list);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: kToolbarHeight + 16),
        BlockedNotice(
          kind: BlockedContentKind.list,
          acct: acct,
          isUnblocking: isUnblocking,
          titleFocusNode: noticeFocus,
          showAnywayFocusNode: showAnywayFocus,
          isRevealing: isRevealing,
          hasRevealError: hasRevealError,
          isUnavailable: isUnavailable,
          onUnblock: () => _unblock(list, acct, block),
          onShowAnyway: () => reveal(
            () => fetchList(
              ref.read(apiProvider),
              widget.id,
              showBlocked: authorId,
            ),
            actorId: authorId,
            onLoaded: _onRevealedLoaded,
          ),
        ),
      ],
    );
  }
}

class _ListHeader extends ConsumerWidget {
  final WandererList list;

  /// Takes focus when the screen moves it to the name of the list.
  final FocusNode? headingFocus;

  /// Shown above the list while a blocked user's list is revealed.
  final Widget? revealBar;

  /// Opens the full-screen map of the list.
  final VoidCallback? onOpenMap;

  const _ListHeader({
    required this.list,
    this.headingFocus,
    this.revealBar,
    this.onOpenMap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Tolerates a null. `Auth.logout()` drops this provider to a value-less
    // AsyncLoading, and a rejected session can now trigger that with this
    // widget mounted (see `Auth._validateInBackground`) rather than only
    // during the splash, where nothing was built yet. `requireValue!` throws
    // in that window; degrading is a frame or two of wrong pixels before the
    // router redirect lands.
    final user = ref.watch(authProvider).value;
    final unit = ref.watch(unitProvider);
    final theme = Theme.of(context);
    final l18n = AppLocalizations.of(context)!;
    // True only while `AsyncLoader` skeletonizes this header over
    // `WandererList.mock()`.
    final isSkeleton = Skeletonizer.maybeOf(context)?.enabled ?? false;

    final avatarUrl = list.getFileUrl(
      user?.serverUrl ?? '',
      list.avatar,
      thumb: '1200x0',
    );
    final author = list.expand?.author;
    final trails = list.expand?.trails ?? [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (avatarUrl == null || revealBar != null)
          const SizedBox(height: kToolbarHeight + 16),
        ?revealBar,
        if (avatarUrl != null)
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Image(
              image: wandererImageProvider(avatarUrl),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),

        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: Focus(
                      focusNode: headingFocus,
                      child: Text(
                        list.name,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  if (list.public) FaIcon(FontAwesomeIcons.globe, size: 18),
                ],
              ),

              if (author != null) ...[
                const SizedBox(height: 4),
                InkWell(
                  onTap: () => context.push(
                    '/profile/${actorHandle(author.preferredUsername, author.domain)}',
                  ),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.all(4.0),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ActorAvatar.fromActor(actor: author, radius: 16),
                        const SizedBox(width: 6),
                        Text(
                          actorHandle(author.preferredUsername, author.domain),
                          style: theme.textTheme.labelLarge,
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 8),

              Text(
                '${list.trailCount} ${l18n.trail(list.trailCount)}',
                style: TextStyle(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  fontSize: 13,
                ),
              ),

              const SizedBox(height: 12),

              Wrap(
                spacing: 10,
                runSpacing: 10,
                children:
                    [
                          StatChip(
                            icon: FontAwesomeIcons.ruler,
                            label: formatDistance(list.distance, unit: unit),
                          ),
                          if (list.duration != null && list.duration! > 0)
                            StatChip(
                              icon: FontAwesomeIcons.clock,
                              label: Duration(seconds: list.duration!.toInt())
                                  .pretty(
                                    abbreviated: true,
                                    tersity: DurationTersity.minute,
                                  ),
                            ),
                          StatChip(
                            icon: FontAwesomeIcons.arrowTrendUp,
                            label: formatElevation(
                              list.elevationGain,
                              unit: unit,
                            ),
                          ),
                          StatChip(
                            icon: FontAwesomeIcons.arrowTrendDown,
                            label: formatElevation(
                              list.elevationLoss,
                              unit: unit,
                            ),
                          ),
                        ]
                        // One clean pill per chip rather than a pill with two
                        // bones inside it, as in `TrailPanel`. Inert when the
                        // skeleton is off.
                        .map(
                          (chip) => Skeleton.unite(
                            borderRadius: BorderRadius.circular(32),
                            child: chip,
                          ),
                        )
                        .toList(),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),
        const Divider(height: 1, thickness: 1),

        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (list.description?.isNotEmpty == true) ...[
                Text(
                  l18n.description,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                // Replaced while loading: Skeletonizer merges Html's rich
                // text into one notched blob, as in `TrailPanel`. The size is
                // passed only while skeletonizing, since `Skeleton.replace`
                // wraps its child in the SizedBox either way.
                Skeleton.replace(
                  width: isSkeleton ? double.infinity : null,
                  height: isSkeleton ? 60 : null,
                  child: html.Html(data: list.description),
                ),
              ],
              Text(
                l18n.map,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              if (trails.isNotEmpty) ...[
                // The mock trails have no geometry, and mounting a map for
                // them would fetch tiles for nothing. A block of the same
                // geometry holds the space instead.
                if (isSkeleton)
                  Skeleton.leaf(
                    child: Container(
                      height: 200,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: const BorderRadius.all(
                          Radius.circular(16),
                        ),
                      ),
                    ),
                  )
                else
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      height: 200,
                      child: Material(
                        child: Stack(
                          children: [
                            _ListMap(
                              list: list,
                              trails: trails,
                              onOpenMap: onOpenMap,
                            ),
                            Align(
                              alignment: Alignment.topRight,
                              child: Padding(
                                padding: const EdgeInsets.all(8.0),
                                child: IconButton(
                                  style: IconButton.styleFrom(
                                    backgroundColor: Theme.of(context)
                                        .canvasColor,
                                  ),
                                  icon: FaIcon(
                                    FontAwesomeIcons
                                        .upRightAndDownLeftFromCenter,
                                    size: 18,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurface,
                                  ),
                                  onPressed: onOpenMap,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  l18n.trail(2),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                ...(trails.map(
                  (t) => TrailListItem(
                    trail: t,
                    onTrailSelect: () => context.push('/trail/${t.id}'),
                  ),
                )),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ListMap extends ConsumerStatefulWidget {
  final WandererList list;
  final List<Trail> trails;
  final VoidCallback? onOpenMap;
  const _ListMap({
    required this.list,
    required this.trails,
    required this.onOpenMap,
  });

  @override
  ConsumerState<_ListMap> createState() => _ListMapState();
}

class _ListMapState extends ConsumerState<_ListMap> {
  static const _trailLayer = TrailLayer();

  ml.MapController? _controller;

  @override
  Widget build(BuildContext context) {
    final allCategories = ref.watch(categoryProvider).value ?? [];
    final allSubcategories = ref.watch(subcategoryProvider);

    final polylines = widget.trails
        .where((t) => t.polyline != null && t.polyline!.isNotEmpty)
        .map(
          (t) => ml.Feature<ml.LineString>(
            geometry: ml.LineString.from(PolylineUtil.decode(t.polyline!)),
          ),
        )
        .toList();

    final lines = widget.trails
        .where((t) => t.polyline != null && t.polyline!.isNotEmpty)
        .map((t) => PolylineUtil.decode(t.polyline!))
        .toList();

    final markers = widget.trails
        .where((t) => t.lat != null && t.lon != null)
        .map((t) {
          final Category? category = t.categoryId != null
              ? allCategories.firstWhereOrNull((c) => c.id == t.categoryId)
              : null;
          final subcategory = t.subcategoryId != null
              ? allSubcategories.firstWhereOrNull(
                  (s) => s.id == t.subcategoryId,
                )
              : null;
          return ml.Marker(
            point: ml.Geographic(lat: t.lat!, lon: t.lon!),
            size: const Size(36, 36),
            // Non-interactive: no GestureDetector wrapper — matches the
            // plain, non-tappable MarkerLayer.
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).primaryColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Center(
                child: trailCategoryIcon(
                  category,
                  subcategory: subcategory,
                  color: Colors.white,
                ),
              ),
            ),
          );
        })
        .toList();

    final combinedBounds = _combinedBounds(widget.trails);

    return TrailCollectionMap(
      disabled: true,
      embedded: true,
      onMapCreated: (controller) => _controller = controller,
      onStyleLoaded: (style) {
        final controller = _controller;
        if (combinedBounds != null && controller != null) {
          // fitBoundsReliably: the first fit after style load silently no-ops on iOS.
          fitBoundsReliably(
            controller,
            bounds: combinedBounds,
            padding: const EdgeInsets.all(40),
            // Duration.zero crashes the Android native binding
            // (animateCamera receives a null duration).
            nativeDuration: const Duration(milliseconds: 1),
          ).ignore();
        }
        _trailLayer.addArrows(style, lines).ignore();
      },
      onMapEvent: (event) {
        if (event is ml.MapEventClick) widget.onOpenMap?.call();
      },
      layers: polylines.isNotEmpty ? trailPolylineLayers(polylines) : null,
      children: [
        if (markers.isNotEmpty) ml.WidgetLayer(markers: markers),
        const WandererMapScalebar(alignment: Alignment.topLeft),
        const WandererAttribution(
          alignment: Alignment.topLeft,
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 44),
        ),
      ],
    );
  }

  ml.LngLatBounds? _combinedBounds(List<Trail> trails) {
    final withBounds = trails.where(
      (t) => t.minLat != 0 || t.maxLat != 0 || t.minLon != 0 || t.maxLon != 0,
    );
    if (withBounds.isEmpty) return null;

    double minLat = double.infinity;
    double maxLat = double.negativeInfinity;
    double minLon = double.infinity;
    double maxLon = double.negativeInfinity;

    for (final t in withBounds) {
      if (t.minLat < minLat) minLat = t.minLat;
      if (t.maxLat > maxLat) maxLat = t.maxLat;
      if (t.minLon < minLon) minLon = t.minLon;
      if (t.maxLon > maxLon) maxLon = t.maxLon;
    }

    return ml.LngLatBounds(
      longitudeEast: maxLon,
      longitudeWest: minLon,
      latitudeNorth: maxLat,
      latitudeSouth: minLat,
    );
  }
}
