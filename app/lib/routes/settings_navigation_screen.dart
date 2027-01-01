import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/services/speech_engine.dart';
import 'package:wanderer/util/language_tag.dart';
import 'package:wanderer/util/route/spoken_text.dart';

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
          SwitchListTile(
            title: Text(l10n.spoken_instructions),
            subtitle: Text(l10n.spoken_instructions_description),
            value: settings.spokenInstructionsEnabled,
            onChanged: (value) => _setSpokenInstructions(context, ref, value),
          ),
        ],
      ),
    );
  }

  /// Switches the voice, and says so if the phone has none for it. The switch
  /// stays on then, because the vibration takes over.
  Future<void> _setSpokenInstructions(
    BuildContext context,
    WidgetRef ref,
    bool enabled,
  ) async {
    // Read before the await: the screen can be gone afterwards.
    final settings = ref.read(localSettingsProvider.notifier);
    final engine = ref.read(speechEngineProvider);
    final toasts = ref.read(toastProvider.notifier);
    final l10n = AppLocalizations.of(context)!;

    await settings.setSpokenInstructionsEnabled(enabled);
    if (!enabled) return;
    // There is no route yet, so this is the voice for a server that answers in
    // the app's language where Valhalla has it.
    final answer = valhallaLanguage(l10n.localeName) ?? 'en';
    final found = await engine.prepare(spokenLanguage(answer, l10n));
    await engine.release();
    if (found || !context.mounted) return;
    toasts.add(
      ToastMessage(
        type: ToastType.warning,
        icon: FontAwesomeIcons.triangleExclamation,
        text: l10n.spoken_instructions_no_voice,
      ),
    );
  }
}
