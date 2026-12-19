import 'package:flutter/material.dart';
import 'package:wanderer/components/trail/track_option_card.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/util/route/track_options.dart';

/// "Recalculate heights" and "Follow roads" in the trail editor, as decided by
/// [trackOptionsFor]. Each change is staged until the trail is saved.
class TrackTransformSwitches extends StatelessWidget {
  final TrackOptions options;

  /// The trail no longer keeps its captured original.
  final bool savedTrack;
  final bool busy;
  final bool followRoads;
  final Future<void> Function({required bool followRoads}) onFollowRoads;
  final Future<void> Function({required bool terrain}) onTerrain;

  const TrackTransformSwitches({
    super.key,
    required this.options,
    required this.savedTrack,
    required this.busy,
    required this.followRoads,
    required this.onFollowRoads,
    required this.onTerrain,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    final children = [
      if (options.showTerrain)
        TrackOptionCard(
          title: l10n.recalculate_heights,
          subtitle: followRoads
              ? l10n.recalculate_heights_follow_roads
              : options.terrainOnUpload
              ? l10n.recalculate_heights_on_upload
              : l10n.recalculate_heights_description,
          value: options.terrain,
          onChanged: options.terrainEnabled
              ? (v) => onTerrain(terrain: v)
              : null,
        ),
      if (options.showFollowRoads)
        TrackOptionCard(
          title: l10n.follow_roads,
          subtitle: savedTrack
              ? l10n.follow_roads_saved_description
              : l10n.follow_roads_description,
          value: followRoads,
          onChanged: options.followRoadsEnabled
              ? (v) => onFollowRoads(followRoads: v)
              : null,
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
