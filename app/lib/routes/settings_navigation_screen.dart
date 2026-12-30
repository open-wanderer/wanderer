import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/local_settings_provider.dart';

class SettingsNavigationScreen extends ConsumerWidget {
  const SettingsNavigationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final settings = ref.watch(localSettingsProvider);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const BackButtonIcon(),
          onPressed: () => context.pop(),
        ),
        title: Text(l10n.navigation),
      ),
      body: ListView(
        children: [
          SwitchListTile(
            title: Text(l10n.off_route_alert),
            subtitle: Text(l10n.off_route_alert_description),
            value: !settings.offRouteAlertDisabled,
            onChanged: (value) => ref
                .read(localSettingsProvider.notifier)
                .setOffRouteAlertEnabled(value),
          ),
          SwitchListTile(
            title: Text(l10n.arrival_alert),
            subtitle: Text(l10n.arrival_alert_description),
            value: !settings.arrivalAlertDisabled,
            onChanged: (value) => ref
                .read(localSettingsProvider.notifier)
                .setArrivalAlertEnabled(value),
          ),
          SwitchListTile(
            title: Text(l10n.turn_cues),
            subtitle: Text(l10n.turn_cues_description),
            value: settings.turnCuesEnabled,
            onChanged: (value) => ref
                .read(localSettingsProvider.notifier)
                .setTurnCuesEnabled(value),
          ),
        ],
      ),
    );
  }
}
