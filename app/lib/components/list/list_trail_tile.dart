import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/components/trail/trail_thumbnail.dart';
import 'package:wanderer/models/trail_summary.dart';
import 'package:wanderer/provider/auth_provider.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/util/format.dart';

/// One trail in the list editor and its trail search.
class ListTrailTile extends ConsumerWidget {
  final TrailSummary trail;
  final VoidCallback? onTap;
  final Widget? trailing;

  const ListTrailTile({
    super.key,
    required this.trail,
    this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverUrl = ref.watch(authProvider).value?.serverUrl ?? '';
    final photo = trail.getFileUrl(
      serverUrl,
      trail.summaryThumbnail,
      thumb: '600x0',
    );
    final location = trail.location;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      onTap: onTap,
      leading: TrailThumbnail(networkUrl: photo, size: 48),
      title: Row(
        children: [
          Flexible(
            child: Text(
              trail.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (!trail.public) ...[
            const SizedBox(width: 6),
            const FaIcon(FontAwesomeIcons.lock, size: 12),
          ],
        ],
      ),
      subtitle: Text(
        [
          formatDistance(trail.distance, unit: ref.watch(unitProvider)),
          if (location != null && location.isNotEmpty) location,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: trailing,
    );
  }
}
