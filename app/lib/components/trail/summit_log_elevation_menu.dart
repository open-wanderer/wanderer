import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/elevation_provider.dart';
import 'package:wanderer/provider/welcome/server_compatibility_provider.dart';
import 'package:wanderer/provider/trail/summit_log_provider.dart';

/// Visibility only: the server's update rule authorises every correction.
bool summitLogHasElevationMenu(SummitLog log, String? actorId) {
  if (actorId == null || actorId.isEmpty) return false;
  return log.id.isNotEmpty &&
      log.author == actorId &&
      log.gpx?.isNotEmpty == true;
}

/// The terrain item needs the server's NodeInfo to announce terrain data; Reset
/// does not. While a correction of the log runs, the button shows a spinner
/// and is disabled.
class SummitLogElevationMenu extends ConsumerWidget {
  final SummitLog summitLog;

  const SummitLogElevationMenu({super.key, required this.summitLog});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l18n = AppLocalizations.of(context)!;
    final action = elevationActionFor(
      summitLogElevationState(summitLog),
      terrainAvailable: ref.watch(terrainElevationAvailableProvider),
    );
    if (action == null) return const SizedBox.shrink();
    final busy = ref
        .watch(elevationCorrectionsInFlightProvider)
        .contains(elevationCorrectionKey('summit_logs', summitLog.id));

    return PopupMenuButton<ElevationDirection>(
      enabled: !busy,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size.square(28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      icon: busy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : FaIcon(
              FontAwesomeIcons.ellipsisVertical,
              size: 14,
              color: Colors.grey[500],
            ),
      itemBuilder: (BuildContext context) => [
        PopupMenuItem<ElevationDirection>(
          value: action,
          enabled: !busy,
          // No confirmation: the switch is reversible with this same item.
          onTap: () => _correct(context, ref, action),
          child: ListTile(
            leading: FaIcon(
              action == ElevationDirection.dem
                  ? FontAwesomeIcons.mountain
                  : FontAwesomeIcons.rotateLeft,
              size: 18,
            ),
            title: Text(
              action == ElevationDirection.dem
                  ? l18n.update_elevation_with_terrain_data
                  : l18n.reset_elevation_data,
            ),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    );
  }

  /// Everything the request needs is read before the first await, because the
  /// card may be rebuilt or disposed meanwhile.
  Future<void> _correct(
    BuildContext context,
    WidgetRef ref,
    ElevationDirection direction,
  ) async {
    final l18n = AppLocalizations.of(context)!;
    final inFlight = ref.read(elevationCorrectionsInFlightProvider.notifier);
    final toasts = ref.read(toastProvider.notifier);
    final container = ProviderScope.containerOf(context);
    try {
      final correction = await inFlight.correct(
        collection: 'summit_logs',
        id: summitLog.id,
        direction: direction,
      );
      if (correction == null) return;
      toasts.add(
        ToastMessage(
          type: ToastType.success,
          icon: FontAwesomeIcons.check,
          text: l18n.elevation_updated,
        ),
      );
      final trail = summitLog.trail;
      if (trail != null) container.invalidate(summitLogListProvider(trail));
    } catch (e) {
      debugPrint('summit_log_elevation_menu: correction failed: $e');
      toasts.add(
        ToastMessage(
          type: ToastType.warning,
          icon: FontAwesomeIcons.circleExclamation,
          text: elevationErrorText(l18n, e),
        ),
      );
    }
  }
}
