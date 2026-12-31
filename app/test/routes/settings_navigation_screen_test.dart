import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/entities/local_settings_entity.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/provider/local_settings_provider.dart';
import 'package:wanderer/provider/toast_provider.dart';
import 'package:wanderer/routes/settings_navigation_screen.dart';
import 'package:wanderer/services/speech_engine.dart';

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

  @override
  Future<void> setSpokenInstructionsEnabled(bool enabled) async {
    state = LocalSettingsEntity(spokenInstructionsEnabled: enabled);
  }
}

class _FakeEngine implements SpeechEngine {
  _FakeEngine({this.hasVoice = true});

  final bool hasVoice;
  final log = <String>[];

  @override
  Future<bool> prepare(String language) async {
    log.add('prepare $language');
    return hasVoice;
  }

  @override
  Future<bool> speak(
    String text, {
    required String language,
    bool ifQuiet = false,
  }) async => hasVoice;

  @override
  Future<void> stop() async => log.add('stop');

  @override
  Future<void> release() async => log.add('release');
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  _FakeEngine engine, {
  String locale = 'en',
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localSettingsProvider.overrideWith(_FakeSettings.new),
        speechEngineProvider.overrideWithValue(engine),
      ],
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: Locale(locale),
        home: const SettingsNavigationScreen(),
      ),
    ),
  );
  return ProviderScope.containerOf(
    tester.element(find.byType(SettingsNavigationScreen)),
  );
}

void main() {
  bool isOn(WidgetTester tester, String title) => tester
      .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, title))
      .value;

  for (final (title, byDefault) in [
    ('Off-route alert', true),
    ('Arrival alert', true),
    ('Turn cues', false),
    ('Spoken instructions', false),
  ]) {
    testWidgets('$title is ${byDefault ? 'on' : 'off'} by default', (
      tester,
    ) async {
      await _pump(tester, _FakeEngine());
      expect(isOn(tester, title), byDefault);

      await tester.tap(find.text(title));
      await tester.pump();
      expect(isOn(tester, title), !byDefault);
      // The others keep their defaults.
      expect(isOn(tester, 'Off-route alert'), title != 'Off-route alert');
      expect(isOn(tester, 'Arrival alert'), title != 'Arrival alert');
      expect(isOn(tester, 'Turn cues'), title == 'Turn cues');
      expect(
        isOn(tester, 'Spoken instructions'),
        title == 'Spoken instructions',
      );
    });
  }

  // French has no texts of its own yet, but servers answer in it. Valhalla has
  // no Basque.
  for (final (locale, voice) in [('de', 'de'), ('fr', 'fr'), ('eu', 'en')]) {
    testWidgets('looks for the $voice voice in $locale and frees the engine', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final container = await _pump(tester, engine, locale: locale);

      final l10n = lookupAppLocalizations(Locale(locale));
      await tester.tap(find.text(l10n.spoken_instructions));
      await tester.pump();

      expect(engine.log, ['prepare $voice', 'release']);
      expect(container.read(toastProvider), isEmpty);
    });
  }

  testWidgets('says so when the phone has no voice, and stays on', (
    tester,
  ) async {
    final engine = _FakeEngine(hasVoice: false);
    final container = await _pump(tester, engine);

    await tester.tap(find.text('Spoken instructions'));
    await tester.pump();

    final toast = container.read(toastProvider).single;
    expect(toast.type, ToastType.warning);
    expect(toast.text, startsWith('Your phone has no offline voice'));
    expect(isOn(tester, 'Spoken instructions'), isTrue);

    // Switching off asks for nothing.
    engine.log.clear();
    await tester.tap(find.text('Spoken instructions'));
    await tester.pump(const Duration(seconds: 5));
    expect(engine.log, isEmpty);
  });
}
