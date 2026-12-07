import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/models/summit_log.dart';
import 'package:wanderer/provider/api_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/provider/trail/elevation_provider.dart';
import 'package:wanderer/provider/trail/summit_log_provider.dart';

/// Visibility only: the server's update rule authorises every correction.
bool summitLogHasElevationMenu(SummitLog log, String? actorId) {
  if (actorId == null || actorId.isEmpty) return false;
  return log.id.isNotEmpty &&
      log.author == actorId &&
      log.gpx?.isNotEmpty == true;
}

/// Renders nothing until the state has loaded, and on servers without the
/// elevation routes or terrain data.
class SummitLogElevationMenu extends ConsumerWidget {
  final SummitLog summitLog;

  const SummitLogElevationMenu({super.key, required this.summitLog});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l18n = AppLocalizations.of(context)!;
    final action = elevationActionFor(
      ref.watch(elevationStateProvider('summit_logs', summitLog.id)).value ??
          ElevationState.unavailable,
    );
    if (action == null) return const SizedBox.shrink();

    return PopupMenuButton<ElevationDirection>(
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        padding: EdgeInsets.zero,
        minimumSize: const Size.square(28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      icon: FaIcon(
        FontAwesomeIcons.ellipsisVertical,
        size: 14,
        color: Colors.grey[500],
      ),
      itemBuilder: (BuildContext context) => [
        PopupMenuItem<ElevationDirection>(
          value: action,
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
    final api = ref.read(apiProvider);
    final toasts = ref.read(toastProvider.notifier);
    final container = ProviderScope.containerOf(context);
    try {
      await requestElevationCorrection(
        api,
        collection: 'summit_logs',
        id: summitLog.id,
        direction: direction,
      );
      toasts.add(
        ToastMessage(
          type: ToastType.success,
          icon: FontAwesomeIcons.check,
          text: l18n.elevation_updated,
        ),
      );
      final trail = summitLog.trail;
      if (trail != null) container.invalidate(summitLogListProvider(trail));
      container.invalidate(elevationStateProvider('summit_logs', summitLog.id));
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
