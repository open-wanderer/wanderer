import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wanderer/components/trail/track_option_card.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/online_status_provider.dart';

/// "Follow roads" / "Recalculate heights" in the trail editor. Each switch
/// re-derives the track from the one the editor started with, so either can be
/// turned off again until the trail is saved.
///
/// With [savedTrack] only "Follow roads" is offered, and it replaces the
/// heights along with the geometry.
///
/// Offline, only a switch whose change needs no request is shown: the one that
/// leaves both transforms off, which just restores the original.
class TrackTransformSwitches extends ConsumerWidget {
  final bool followRoads;
  final bool recalcHeights;
  final bool savedTrack;
  final bool busy;
  final Future<void> Function({
    required bool followRoads,
    required bool recalcHeights,
  })
  onChanged;

  const TrackTransformSwitches({
    super.key,
    required this.followRoads,
    required this.recalcHeights,
    required this.savedTrack,
    required this.busy,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isOnline = ref.watch(onlineStatusProvider);
    final heights = !savedTrack && recalcHeights;

    bool possible(bool roads, bool heights) => isOnline || (!roads && !heights);

    final children = [
      if (!savedTrack && possible(followRoads, !heights))
        TrackOptionCard(
          title: l10n.recalculate_heights,
          subtitle: l10n.recalculate_heights_description,
          value: heights,
          onChanged: busy
              ? null
              : (v) => onChanged(followRoads: followRoads, recalcHeights: v),
        ),
      if (possible(!followRoads, heights))
        TrackOptionCard(
          title: l10n.follow_roads,
          subtitle: savedTrack
              ? l10n.follow_roads_saved_description
              : l10n.follow_roads_description,
          value: followRoads,
          onChanged: busy
              ? null
              : (v) => onChanged(followRoads: v, recalcHeights: heights),
        ),
      if (busy) const LinearProgressIndicator(minHeight: 2),
    ];
    if (children.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: children,
      ),
    );
  }
}
