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
}

void main() {
  testWidgets('the off-route alert is on by default and can be switched off', (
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

    bool value() =>
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value;
    expect(value(), isTrue);

    await tester.tap(find.text('Off-route alert'));
    await tester.pump();
    expect(value(), isFalse);
  });
}
