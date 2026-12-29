import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/trail/photo_collage.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/waypoint.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/util/format.dart';

/// A waypoint as a compact row for the trail editor. The trail page shows the
/// same waypoint as a [WaypointCard], with large photos.
///
/// Tapping the photo opens the gallery, tapping the rest edits the waypoint.
class WaypointListItem extends ConsumerWidget {
  const WaypointListItem({
    super.key,
    required this.waypoint,
    required this.onEdit,
    required this.onDelete,
  });

  final Waypoint waypoint;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context)!;
    final unit = ref.watch(unitProvider);
    final serverUrl = ref.watch(authProvider).value?.serverUrl ?? '';

    // Downloaded photos are in both lists; the local copies also work offline.
    final photos = waypoint.localPhotos.isNotEmpty
        ? waypoint.localPhotos.map(PhotoSource.local).toList()
        : waypoint.photos
              .map((p) => waypoint.getFileUrl(serverUrl, p, thumb: '200x0'))
              .nonNulls
              .map(PhotoSource.network)
              .toList();

    final name = waypoint.name ?? '';
    final description = waypoint.description ?? '';
    final distance = waypoint.distanceFromStart;
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
    );

    return Material(
      color: theme.cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              _Thumbnail(icon: waypoint.icon, photos: photos),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.isEmpty ? l10n.waypoints(1) : name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      distance != null
                          ? '${l10n.after} ${formatDistance(distance, unit: unit)}'
                          : '${waypoint.lat.toStringAsFixed(5)}, '
                                '${waypoint.lon.toStringAsFixed(5)}',
                      style: secondary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (description.isNotEmpty)
                      Text(
                        description,
                        style: secondary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: l10n.edit,
                icon: const FaIcon(FontAwesomeIcons.pen, size: 14),
                visualDensity: VisualDensity.compact,
                onPressed: onEdit,
              ),
              IconButton(
                tooltip: l10n.delete,
                icon: const FaIcon(
                  FontAwesomeIcons.trash,
                  size: 14,
                  color: Colors.red,
                ),
                visualDensity: VisualDensity.compact,
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The first photo with the number of photos if there are more, or the
/// waypoint's icon if there is none.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.icon, required this.photos});

  static const double _size = 56;

  final FaIconData icon;
  final List<PhotoSource> photos;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox.square(
        dimension: _size,
        child: photos.isEmpty
            ? ColoredBox(
                color: scheme.secondaryContainer,
                child: Center(
                  child: FaIcon(icon, size: 20, color: scheme.onSurface),
                ),
              )
            : GestureDetector(
                // Also while the photo is loading or missing.
                behavior: HitTestBehavior.opaque,
                onTap: () => openPhotoGallery(context, photos, 0),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    photos.first.buildImage(fit: BoxFit.cover),
                    if (photos.length > 1)
                      Positioned(
                        right: 4,
                        bottom: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${photos.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}
