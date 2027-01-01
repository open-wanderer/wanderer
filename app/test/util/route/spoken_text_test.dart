import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/i18n/app_localizations_de.dart';
import 'package:wanderer/i18n/app_localizations_en.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/language_tag.dart';
import 'package:wanderer/util/route/maneuver.dart';
import 'package:wanderer/util/route/spoken_text.dart';

/// A language without texts of its own gets the English ones.
class _Copied extends AppLocalizationsEn {
  _Copied() : super('fr');
}

/// A language with all texts, told apart from English by being German.
class _Translated extends AppLocalizationsDe {
  _Translated() : super('fr');
}

class _OneTurnMissing extends _Translated {
  @override
  String get maneuver_ferry => 'Take the ferry';
}

class _PatternMissing extends _Translated {
  @override
  String spoken_turn_meters(int count, String instruction) =>
      AppLocalizationsEn().spoken_turn_meters(count, instruction);
}

/// What the server says to turn right and left, by the language it answers in.
const _right = {
  'en': 'Turn right onto Hauptstraße.',
  'de': 'Rechts auf Hauptstraße abbiegen.',
  'fr': 'Tournez à droite sur Hauptstraße.',
};
const _left = {
  'en': 'Turn left.',
  'de': 'Links abbiegen.',
  'fr': 'Tournez à gauche.',
};

NavigateManeuver _turn(
  String response, {
  int type = 10,
  Map<String, String> sentences = _right,
}) => NavigateManeuver(
  instruction: sentences[response.split('-').first] ?? 'instruction',
  length: 0,
  beginShapeIndex: 0,
  type: type,
);

NavigateManeuver _turnLeft(String response, {int type = 15}) =>
    _turn(response, type: type, sentences: _left);

SpokenText? _say(
  AppLocalizations localizations, {
  String response = 'en',
  int type = 10,
  double meters = 87,
  NavigateManeuver? then,
  double thenMeters = 0,
  String unit = 'metric',
}) => spokenTurn(
  _turn(response, type: type),
  meters,
  then,
  thenMeters,
  responseLanguage: response,
  localizations: localizations,
  unit: unit,
);

SpokenText? _offRoute(AppLocalizations localizations, String response) =>
    spokenPhrase(
      (l) => l.off_route_title,
      responseLanguage: response,
      localizations: localizations,
    );

void main() {
  final german = lookupAppLocalizations(const Locale('de'));
  final english = lookupAppLocalizations(const Locale('en'));

  bool hasWords(int type) =>
      maneuverTextIn(
        'de',
        _turn('en', type: type),
        responseLanguage: '',
        localizations: german,
      ) !=
      null;

  group('in German', () {
    test('words the turn itself when the server answers in English', () {
      expect(_say(german), (
        text: 'In 90 Metern: Rechts abbiegen',
        language: 'de',
      ));
    });

    test('says the server\'s German sentence with the street', () {
      expect(_say(german, response: 'de-DE'), (
        text: 'In 90 Metern: Rechts auf Hauptstraße abbiegen.',
        language: 'de',
      ));
    });

    test('joins two turns', () {
      expect(
        _say(
          german,
          response: 'de-DE',
          then: _turnLeft('de'),
          thenMeters: 20,
        )!.text,
        'In 90 Metern: Rechts auf Hauptstraße abbiegen. '
        'Dann nach 20 Metern: Links abbiegen.',
      );
    });

    test('never contains another language', () {
      final foreign = <String>{
        for (var type = 0; type <= 40; type++)
          ?maneuverTextIn(
            'en',
            _turn('de', type: type),
            responseLanguage: '',
            localizations: german,
          ),
        _right['en']!,
        _left['en']!,
        _right['fr']!,
        _left['fr']!,
        'metres',
        'feet',
        'Then,',
        'You\'ve left',
      };

      void check(SpokenText? said, String reason) {
        if (said == null) return;
        expect(said.language, 'de', reason: reason);
        for (final phrase in foreign) {
          expect(said.text.contains(phrase), isFalse, reason: reason);
        }
      }

      for (final response in ['en', 'de-DE', 'fr-FR']) {
        final ownSentences = response == 'de-DE';
        for (var type = 0; type <= 40; type++) {
          for (final unit in ['metric', 'imperial']) {
            final reason = '$response, type $type, $unit';
            final said = [
              _say(german, response: response, type: type, unit: unit),
              _say(
                german,
                response: response,
                then: _turnLeft(response, type: type),
                thenMeters: 20,
                unit: unit,
              ),
            ];
            for (final sentence in said) {
              check(sentence, reason);
              expect(
                sentence != null,
                ownSentences || hasWords(type),
                reason: reason,
              );
            }
          }
        }
        final offRoute = _offRoute(german, response);
        expect(offRoute?.language, 'de');
        check(offRoute, response);
        expect(spokenLanguage(response, german), 'de');
      }
    });

    test('has nothing to say for a turn without words', () {
      for (final type in [0, 25, 30, 31, 32, 33, 34, 35, 36, 99]) {
        expect(_say(german, type: type), isNull, reason: 'type $type');
        expect(
          _say(german, type: type, then: _turnLeft('en'), thenMeters: 20),
          isNull,
          reason: 'type $type first',
        );
        expect(
          _say(german, then: _turnLeft('en', type: type), thenMeters: 20),
          isNull,
          reason: 'type $type second',
        );
      }
    });
  });

  group('in English', () {
    test('says the server\'s sentence, whatever the type', () {
      for (final type in [0, 10]) {
        expect(_say(english, type: type), (
          text: 'In 90 metres: Turn right onto Hauptstraße.',
          language: 'en',
        ));
      }
    });

    test('words the turn itself when the server answers in German', () {
      expect(_say(english, response: 'de-DE'), (
        text: 'In 90 metres: Turn right',
        language: 'en',
      ));
      expect(_say(english, response: 'de-DE', type: 0), isNull);
    });

    test('gives feet with imperial units', () {
      expect(
        _say(english, unit: 'imperial')!.text,
        'In 300 feet: Turn right onto Hauptstraße.',
      );
    });

    test('joins two close turns with one full stop', () {
      expect(
        _say(english, then: _turnLeft('en'), thenMeters: 20)!.text,
        'In 90 metres: Turn right onto Hauptstraße. '
        'Then, after 20 metres: Turn left.',
      );
      expect(
        _say(
          english,
          response: 'de-DE',
          then: _turnLeft('de'),
          thenMeters: 20,
        )!.text,
        'In 90 metres: Turn right. Then, after 20 metres: Turn left',
      );
    });

    test('rounds distances', () {
      String text(double meters, {String unit = 'metric'}) =>
          _say(english, meters: meters, unit: unit)!.text.split(':').first;
      const feet = 0.3048;

      expect(text(44), 'In 40 metres');
      expect(text(46), 'In 50 metres');
      expect(text(98 * feet, unit: 'imperial'), 'In 100 feet');
      expect(text(260 * feet, unit: 'imperial'), 'In 250 feet');
      expect(text(84 * feet, unit: 'imperial'), 'In 80 feet');
      expect(_say(english, meters: 9)!.text, 'Turn right onto Hauptstraße.');
      expect(
        _say(english, meters: 9, unit: 'imperial')!.text,
        'Turn right onto Hauptstraße.',
      );
    });

    test('never puts the second turn closer than 10', () {
      expect(
        _say(english, then: _turnLeft('en'), thenMeters: 3)!.text,
        endsWith('Then, after 10 metres: Turn left.'),
      );
      expect(
        _say(
          english,
          then: _turnLeft('en'),
          thenMeters: 1,
          unit: 'imperial',
        )!.text,
        endsWith('Then, after 10 feet: Turn left.'),
      );
    });
  });

  group('in a language without texts', () {
    test('speaks English when the server does', () {
      expect(_say(_Copied()), _say(english));
      expect(spokenLanguage('en', _Copied()), 'en');
      expect(_offRoute(_Copied(), 'en'), (
        text: 'You\'ve left the trail',
        language: 'en',
      ));
    });

    test('says only the server\'s sentences in that language', () {
      expect(_say(_Copied(), response: 'fr-FR'), (
        text: 'Tournez à droite sur Hauptstraße.',
        language: 'fr',
      ));
      expect(
        _say(
          _Copied(),
          response: 'fr-FR',
          then: _turnLeft('fr'),
          thenMeters: 20,
        )!.text,
        'Tournez à droite sur Hauptstraße. Tournez à gauche.',
      );
      expect(_offRoute(_Copied(), 'fr-FR'), isNull);
    });

    test('gets its own voice once every turn has words', () {
      expect(_say(_Translated()), (
        text: 'In 90 Metern: Rechts abbiegen',
        language: 'fr',
      ));
      expect(_offRoute(_Translated(), 'en')?.language, 'fr');
    });

    test('stays English while one turn is missing', () {
      expect(spokenLanguage('en', _OneTurnMissing()), 'en');
      expect(_say(_OneTurnMissing()), _say(english));
      expect(_offRoute(_OneTurnMissing(), 'en'), _offRoute(english, 'en'));
    });

    test('leaves out a distance it cannot word', () {
      expect(_say(_PatternMissing()), (
        text: 'Rechts abbiegen',
        language: 'fr',
      ));
    });
  });

  test('start and end of a navigation are said in the app\'s language', () {
    SpokenText? say(String app, String response, bool start) => spokenPhrase(
      (l) => start ? l.spoken_start : l.spoken_arrival,
      responseLanguage: response,
      localizations: lookupAppLocalizations(Locale(app)),
    );
    expect(say('de', 'en', true), (text: 'Los geht\'s', language: 'de'));
    expect(say('de', 'de-DE', false), (
      text: 'Route geschafft',
      language: 'de',
    ));
    expect(say('en', 'en-US', true), (text: 'Let\'s go', language: 'en'));
    expect(say('eu', 'en-US', false), (
      text: 'Trail completed',
      language: 'en',
    ));
  });

  test('one navigation has one voice, the app\'s or English', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final app = locale.languageCode;
      final localizations = lookupAppLocalizations(locale);
      for (final response in ['en', 'de-DE', valhallaLanguage(app) ?? app]) {
        final said = [
          for (var type = 0; type <= 40; type++)
            ?_say(localizations, response: response, type: type),
          ?_offRoute(localizations, response),
        ];
        final voice = spokenLanguage(response, localizations);
        final reason = '$app, response $response';
        expect({app, 'en'}, contains(voice), reason: reason);
        expect({for (final s in said) s.language}, {voice}, reason: reason);
      }
    }
  });
}
