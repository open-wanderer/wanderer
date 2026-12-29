import 'package:collection/collection.dart';
import 'package:duration/duration.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:wanderer/components/base/actor_avatar.dart';
import 'package:wanderer/components/base/wanderer_photo.dart';
import 'package:wanderer/components/profile/timeline_spine.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/actor.dart';
import 'package:wanderer/models/category.dart';
import 'package:wanderer/models/feed_item.dart';
import 'package:wanderer/models/list.dart';
import 'package:wanderer/models/subcategory.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/trail/subcategory_provider.dart';
import 'package:wanderer/theme/colors.dart';
import 'package:wanderer/util/format.dart';
import 'package:wanderer/util/relative_time.dart';
import 'package:wanderer/util/timeline.dart';
import 'package:wanderer/util/trail/route_location.dart';

/// Photos of a trail shown side by side.
const int _kMaxPhotos = 2;

/// Characters of a list description or summit log text shown in a post.
const int _kTextLength = 160;

/// A trail, list or summit log on the timeline of [profileActor].
class TimelinePostRow extends StatelessWidget {
  final FeedItem item;
  final Actor profileActor;

  /// The profile's handle when it belongs to another instance. The posts then
  /// carry that instance's ids, see [recordLocation].
  final String? remoteHandle;

  const TimelinePostRow({
    super.key,
    required this.item,
    required this.profileActor,
    this.remoteHandle,
  });

  /// The handle needed to open a record by the given author, who can be
  /// somebody else than the owner of the profile.
  String? _handleOf(String? username, String? domain) {
    if (remoteHandle == null) return null;
    if (username == null || domain == null || domain.isEmpty) {
      return remoteHandle;
    }
    return '@$username@$domain';
  }

  VoidCallback _open(
    BuildContext context,
    String base,
    String id, {
    String? username,
    String? domain,
  }) =>
      () => context.push(
        recordLocation(base, id, remoteHandle: _handleOf(username, domain)),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final (icon, verb, card) = switch (item) {
      FeedItemTrail(:final trail) => (
        FontAwesomeIcons.route,
        l10n.timeline_shared_trail,
        _TrailCard(
          trail: trail,
          onTap: _open(
            context,
            '/trail',
            trail.id,
            username: trail.expand?.author?.preferredUsername,
            domain: trail.expand?.author?.domain,
          ),
        ),
      ),
      FeedItemList(:final list, :final previewTrails) => (
        FontAwesomeIcons.listUl,
        l10n.timeline_created_list,
        _ListPostCard(
          list: list,
          previewTrails: previewTrails,
          onTap: _open(
            context,
            '/list',
            list.id,
            username: list.expand?.author?.preferredUsername,
            domain: list.expand?.author?.domain,
          ),
          onTrailTap: (trail) => _open(
            context,
            '/trail',
            trail.id,
            username: trail.authorUsername,
            domain: trail.authorDomain,
          )(),
        ),
      ),
      FeedItemSummitLog(:final log) => (
        FontAwesomeIcons.mountain,
        l10n.timeline_logged_summit,
        _SummitLogPostCard(
          log: log,
          onTap: switch (log.expand?.trail) {
            null => null,
            final trail => _open(
              context,
              '/trail',
              trail.id,
              username: trail.expand?.author?.preferredUsername,
              domain: trail.expand?.author?.domain,
            ),
          },
        ),
      ),
    };

    return TimelineSpineRow(
      node: TimelineNode(icon: icon),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PostHeader(
              actor: profileActor,
              verb: verb,
              posted: postedAt(item),
            ),
            const SizedBox(height: 8),
            card,
          ],
        ),
      ),
    );
  }
}

class _PostHeader extends StatelessWidget {
  final Actor actor;
  final String verb;
  final DateTime? posted;

  const _PostHeader({
    required this.actor,
    required this.verb,
    required this.posted,
  });

  @override
  Widget build(BuildContext context) {
    final posted = this.posted;
    return Row(
      children: [
        // Replaced so a mock post neither shows the avatar's fallback nor
        // fetches one.
        Skeleton.replace(
          replacement: const Bone.circle(size: 24),
          child: ActorAvatar.fromActor(actor: actor, radius: 12),
        ),
        const SizedBox(width: 8),
        Expanded(
          // The time stands at the end of the line, or below the text where
          // both do not fit.
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: actor.preferredUsername,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    TextSpan(text: ' $verb'),
                  ],
                ),
                style: const TextStyle(fontSize: 13),
              ),
              if (posted != null)
                Text(
                  formatTimeAgo(posted, Localizations.localeOf(context)),
                  style: TextStyle(
                    fontSize: 13,
                    color: timelineMutedColor(context),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The bordered surface of a post.
class _PostCard extends StatelessWidget {
  final Widget child;
  const _PostCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).brightness == Brightness.dark
          ? AppColors.timelineCardDark
          : AppColors.timelineCardLight,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: timelineLineColor(context)),
      ),
      child: child,
    );
  }
}

class _Title extends StatelessWidget {
  final String text;
  final double fontSize;
  const _Title(this.text, {this.fontSize = 16});

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w600),
  );
}

/// Muted text below a title.
class _Meta extends StatelessWidget {
  final String text;
  final double fontSize;
  const _Meta(this.text, {this.fontSize = 14});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Text(
      text,
      style: TextStyle(fontSize: fontSize, color: timelineMutedColor(context)),
    ),
  );
}

/// The start of a rich text, or nothing when it has none.
class _Excerpt extends StatelessWidget {
  final String? html;
  const _Excerpt(this.html);

  @override
  Widget build(BuildContext context) {
    final preview = formatHtmlAsTextPreview(html, _kTextLength);
    if (preview.text.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        preview.truncated ? '${preview.text}…' : preview.text,
        style: const TextStyle(fontSize: 14),
      ),
    );
  }
}

/// A photo that fills its box, and a plain area when it cannot be loaded.
class _Photo extends ConsumerWidget {
  final String? Function(String serverUrl) url;
  const _Photo(this.url);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverUrl = ref.watch(
      authProvider.select((auth) => auth.value?.serverUrl),
    );
    final resolved = serverUrl == null ? null : url(serverUrl);
    Widget empty(BuildContext context) => Center(
      child: FaIcon(
        FontAwesomeIcons.route,
        size: 14,
        color: timelineMutedColor(context),
      ),
    );
    return ExcludeSemantics(
      child: ColoredBox(
        color: Theme.of(context).brightness == Brightness.dark
            ? AppColors.timelineNodeDark
            : AppColors.timelineNodeLight,
        child: resolved == null
            ? empty(context)
            : WandererPhoto.network(resolved, errorBuilder: empty),
      ),
    );
  }
}

class _TrailCard extends ConsumerWidget {
  final Trail trail;
  final VoidCallback onTap;

  const _TrailCard({required this.trail, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unit = ref.watch(unitProvider);
    final locale = Localizations.localeOf(context);
    final photos = coverFirst(
      trail.photos,
      trail.thumbnail,
    ).take(_kMaxPhotos).toList();

    // The category comes with the trail: a remote profile's categories have
    // other ids than the ones this app has loaded.
    final category = trail.expand?.category?.displayName(locale);
    final subcategoryId = trail.subcategory;
    final subcategory = subcategoryId == null || subcategoryId.isEmpty
        ? null
        : ref
              .watch(subcategoryProvider)
              .firstWhereOrNull((s) => s.id == subcategoryId)
              ?.displayName(locale);
    final meta = [
      if (trail.location?.isNotEmpty == true) trail.location!,
      if (category != null)
        subcategory == null ? category : '$category / $subcategory',
    ].join(' · ');
    final duration = trailDisplayDuration(trail) ?? 0;

    return _PostCard(
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (photos.isNotEmpty)
              SizedBox(
                height: photos.length == 1 ? 180 : 150,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 1,
                  children: [
                    for (final photo in photos)
                      Expanded(
                        child: _Photo(
                          (server) =>
                              trail.getFileUrl(server, photo, thumb: '600x0'),
                        ),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Title(trail.name, fontSize: 18),
                  if (meta.isNotEmpty) _Meta(meta),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 16,
                    runSpacing: 4,
                    children: [
                      _Stat(
                        icon: FontAwesomeIcons.leftRight,
                        label: formatDistance(trail.distance, unit: unit),
                      ),
                      _Stat(
                        icon: FontAwesomeIcons.arrowTrendUp,
                        label: formatElevation(trail.elevationGain, unit: unit),
                      ),
                      if (duration > 0)
                        _Stat(
                          icon: FontAwesomeIcons.solidClock,
                          label: Duration(seconds: duration.toInt()).pretty(
                            abbreviated: true,
                            tersity: DurationTersity.minute,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final FaIconData icon;
  final String label;
  const _Stat({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final color = timelineMutedColor(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(child: FaIcon(icon, size: 12, color: color)),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label, style: TextStyle(fontSize: 14, color: color)),
        ),
      ],
    );
  }
}

class _ListPostCard extends ConsumerWidget {
  final WandererList list;
  final List<ListPreviewTrail> previewTrails;
  final VoidCallback onTap;
  final ValueChanged<ListPreviewTrail> onTrailTap;

  const _ListPostCard({
    required this.list,
    required this.previewTrails,
    required this.onTap,
    required this.onTrailTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final unit = ref.watch(unitProvider);
    final more = list.trailCount - previewTrails.length;
    const divider = Divider(height: 1, indent: 16, endIndent: 16);

    return _PostCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (list.avatar?.isNotEmpty == true) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox.square(
                        dimension: 56,
                        child: _Photo(
                          (server) => list.getFileUrl(
                            server,
                            list.avatar,
                            thumb: '600x0',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Title(list.name),
                        _Meta(
                          '${list.trailCount} ${l10n.trail(list.trailCount)}',
                        ),
                        _Excerpt(list.description),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final trail in previewTrails) ...[
            divider,
            InkWell(
              onTap: () => onTrailTap(trail),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox.square(
                        dimension: 40,
                        child: _Photo(
                          (server) => trail.getFileUrl(
                            server,
                            coverFirst(
                              trail.photos,
                              trail.thumbnail,
                            ).firstOrNull,
                            thumb: '600x0',
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            trail.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          _Meta(
                            '${formatDistance(trail.distance, unit: unit)} · '
                            '${formatElevation(trail.elevationGain, unit: unit)}',
                            fontSize: 13,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (previewTrails.isNotEmpty && more > 0) ...[
            divider,
            InkWell(
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                alignment: Alignment.centerLeft,
                child: _Meta(l10n.timeline_list_more(more), fontSize: 13),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SummitLogPostCard extends ConsumerWidget {
  final SummitLog log;
  final VoidCallback? onTap;

  const _SummitLogPostCard({required this.log, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unit = ref.watch(unitProvider);
    final locale = Localizations.localeOf(context).toString();
    // The day the hiker entered, stored as midnight UTC: not converted to the
    // local time zone, which could move it to the day before.
    final date = DateTime.tryParse(log.date);
    final dateLabel = date == null ? '' : dateFormatYMMMd(locale).format(date);
    final trailName = log.expand?.trail?.name;
    final meta = [
      if (trailName != null && dateLabel.isNotEmpty) dateLabel,
      if ((log.distance ?? 0) > 0) formatDistance(log.distance, unit: unit),
      if ((log.elevationGain ?? 0) > 0)
        formatElevation(log.elevationGain, unit: unit),
    ].join(' · ');

    return _PostCard(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Title(trailName ?? dateLabel),
              if (meta.isNotEmpty) _Meta(meta),
              _Excerpt(log.text),
            ],
          ),
        ),
      ),
    );
  }
}
