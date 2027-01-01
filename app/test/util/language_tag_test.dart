import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/util/language_tag.dart';

void main() {
  group('appLanguage', () {
    testWidgets('is the chosen one, else the phone\'s', (tester) async {
      tester.platformDispatcher.localesTestValue = const [
        Locale('da', 'DK'),
        Locale('de', 'CH'),
      ];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);

      expect(appLanguage(null), 'de');
      expect(appLanguage(const Locale('fr')), 'fr');
    });

    testWidgets('is what the app shows for a language it does not have', (
      tester,
    ) async {
      tester.platformDispatcher.localesTestValue = const [Locale('da', 'DK')];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);

      expect(
        appLanguage(null),
        AppLocalizations.supportedLocales.first.languageCode,
      );
    });
  });

  group('valhallaLanguage', () {
    test('has a tag for every language of the app but Basque', () {
      final tags = {
        for (final locale in AppLocalizations.supportedLocales)
          locale.languageCode: valhallaLanguage(locale.languageCode),
      };
      expect(tags, {
        'ca': 'ca-ES',
        'cs': 'cs-CZ',
        'de': 'de-DE',
        'en': 'en-US',
        'es': 'es-ES',
        'eu': null,
        'fr': 'fr-FR',
        'hu': 'hu-HU',
        'it': 'it-IT',
        'nl': 'nl-NL',
        'no': 'nb-NO',
        'pl': 'pl-PL',
        'pt': 'pt-PT',
        'ru': 'ru-RU',
        'zh': 'zh-CN',
      });
    });
  });

  group('sameLanguage', () {
    test('ignores where it is spoken', () {
      expect(sameLanguage('de', 'de-DE'), isTrue);
      expect(sameLanguage('en_GB', 'en-US'), isTrue);
      expect(sameLanguage('de', 'en'), isFalse);
    });

    test('takes no and nb for the same', () {
      expect(sameLanguage('no', 'nb-NO'), isTrue);
    });
  });

  group('voiceTags', () {
    test('asks for the phone\'s own accent first', () {
      expect(voiceTags('en', const [Locale('de', 'DE'), Locale('en', 'GB')]), [
        'en-GB',
        'en-US',
        'en',
      ]);
    });

    test('keeps only language and country of a phone locale', () {
      const locale = Locale.fromSubtags(
        languageCode: 'zh',
        scriptCode: 'Hans',
        countryCode: 'SG',
      );
      expect(voiceTags('zh', const [locale]), ['zh-SG', 'zh-CN', 'zh']);
    });

    test('takes French from France on a German phone', () {
      expect(voiceTags('fr', const [Locale('de', 'DE'), Locale('fr')]), [
        'fr-FR',
        'fr',
      ]);
    });

    test('finds Norwegian under both names', () {
      expect(voiceTags('no', const []), ['nb-NO', 'nb']);
      expect(voiceTags('nb', const [Locale('nb', 'NO')]), ['nb-NO', 'nb']);
      expect(voiceTags('no', const [Locale('no', 'NO')]), [
        'no-NO',
        'nb-NO',
        'nb',
      ]);
    });

    test('has no duplicates', () {
      expect(voiceTags('de', const [Locale('de', 'DE'), Locale('de', 'DE')]), [
        'de-DE',
        'de',
      ]);
      expect(voiceTags('eu', const []), ['eu']);
    });
  });
}
