import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/local_settings_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/routes/settings_navigation_screen.dart';

class _FakeSettings extends LocalSettingsNotifier {
  @override
  LocalSettingsEntity build() => LocalSettingsEntity();

  @override
  Future<void> setOffRouteAlertEnabled(bool enabled) async {
    state = LocalSettingsEntity(offRouteAlertDisabled: !enabled);
  }

  @override
  Future<void> setArrivalAlertEnabled(bool enabled) async {
    state = LocalSettingsEntity(arrivalAlertDisabled: !enabled);
  }

  @override
  Future<void> setTurnCuesEnabled(bool enabled) async {
    state = LocalSettingsEntity(turnCuesEnabled: enabled);
  }
}

void main() {
  for (final (title, byDefault) in [
    ('Off-route alert', true),
    ('Arrival alert', true),
    ('Turn cues', false),
  ]) {
    testWidgets('$title is ${byDefault ? 'on' : 'off'} by default', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [localSettingsProvider.overrideWith(_FakeSettings.new)],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: Locale('en'),
            home: SettingsNavigationScreen(),
          ),
        ),
      );

      bool isOn(String title) => tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
          .value;
      expect(isOn(title), byDefault);

      await tester.tap(find.text(title));
      await tester.pump();
      expect(isOn(title), !byDefault);
      // The others keep their defaults.
      expect(isOn('Off-route alert'), title != 'Off-route alert');
      expect(isOn('Arrival alert'), title != 'Arrival alert');
      expect(isOn('Turn cues'), title == 'Turn cues');
    });
  }
}
