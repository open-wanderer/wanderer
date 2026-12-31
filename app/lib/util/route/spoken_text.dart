import 'dart:math' as math;

import 'package:wanderer/i18n/app_localizations.dart';
import 'package:wanderer/i18n/app_localizations_en.dart';
import 'package:wanderer/models/navigate_response.dart';
import 'package:wanderer/util/language_tag.dart';
import 'package:wanderer/util/route/maneuver.dart';

/// A sentence to say, and the language of the voice it needs.
typedef SpokenText = ({String text, String language});

/// One of the sentences around an instruction, filled in.
typedef _Pattern = String Function(
  AppLocalizations l,
  int count,
  String instruction,
);

const _feetPerMeter = 3.28084;

/// Closer than this, the turn is here and a distance says nothing.
const _minSpokenMeters = 10.0;

final _english = AppLocalizationsEn();
final _sentenceEnd = RegExp(r'[.!?。！？]$');

/// The language the voice of a navigation speaks: the app's if the response is
/// in it or the app has words in it for every turn, else English.
///
/// One answer for the whole navigation, so that a single missing text cannot
/// switch a hike back and forth between two languages.
String spokenLanguage(String responseLanguage, AppLocalizations localizations) {
  final app = localizations.localeName;
  return sameLanguage(app, responseLanguage) || _wordsEveryTurn(localizations)
      ? app
      : 'en';
}

/// What to say for a cue of `TurnCues`, or null if a turn in it has no text in
/// the voice's language.
SpokenText? spokenTurn(
  NavigateManeuver maneuver,
  double meters,
  NavigateManeuver? then,
  double thenMeters, {
  required String responseLanguage,
  required AppLocalizations localizations,
  required String unit,
}) {
  final language = spokenLanguage(responseLanguage, localizations);
  String? words(NavigateManeuver m) => maneuverTextIn(
    language,
    m,
    responseLanguage: responseLanguage,
    localizations: localizations,
  );

  final first = words(maneuver);
  final second = then == null ? null : words(then);
  if (first == null || (then != null && second == null)) return null;

  // The distance is the app's own words. Without a translation the instruction
  // is said alone rather than in two languages.
  String around(_Pattern pattern, int count, String instruction) {
    if (sameLanguage(language, 'en')) {
      return pattern(_english, count, instruction);
    }
    final filled = pattern(localizations, count, instruction);
    return filled == pattern(_english, count, instruction)
        ? instruction
        : filled;
  }

  final imperial = unit == 'imperial';
  var text = meters < _minSpokenMeters
      ? first
      : around(
          imperial
              ? (l, c, i) => l.spoken_turn_feet(c, i)
              : (l, c, i) => l.spoken_turn_meters(c, i),
          _rounded(meters, imperial: imperial),
          first,
        );
  if (second != null) {
    final next = around(
      imperial
          ? (l, c, i) => l.spoken_then_feet(c, i)
          : (l, c, i) => l.spoken_then_meters(c, i),
      math.max(10, _rounded(thenMeters, imperial: imperial)),
      second,
    );
    // The server's sentences bring their own full stop, the app's words none.
    final stop = _sentenceEnd.hasMatch(text) ? '' : '.';
    text = '$text$stop $next';
  }
  return (text: text, language: language);
}

/// A sentence of the app's own, such as `(l) => l.off_route_title`, or null
/// without a text in the voice's language.
SpokenText? spokenPhrase(
  String Function(AppLocalizations l) phrase, {
  required String responseLanguage,
  required AppLocalizations localizations,
}) {
  final language = spokenLanguage(responseLanguage, localizations);
  final english = phrase(_english);
  if (sameLanguage(language, 'en')) return (text: english, language: language);
  final text = phrase(localizations);
  return text == english ? null : (text: text, language: language);
}

/// Whether the app has words of its own for every turn that can be announced.
/// Types without English words are the server's alone, in any language.
bool _wordsEveryTurn(AppLocalizations localizations) {
  // Well beyond Valhalla's types, so that a new one is covered by itself.
  for (var type = 0; type < 100; type++) {
    final turn = NavigateManeuver(
      instruction: '',
      length: 0,
      beginShapeIndex: 0,
      type: type,
    );
    // In the middle of a route: the start and the end are never announced.
    if (!isManeuverAction([turn, turn, turn], 1)) continue;
    String? words(String language) => maneuverTextIn(
      language,
      turn,
      responseLanguage: '',
      localizations: localizations,
    );
    if (words('en') != null && words(localizations.localeName) == null) {
      return false;
    }
  }
  return true;
}

/// Metres to 10; feet to 50 from 100 up, and to 10 below.
int _rounded(double meters, {required bool imperial}) {
  final distance = imperial ? meters * _feetPerMeter : meters;
  final step = imperial && distance >= 100 ? 50 : 10;
  return (distance / step).round() * step;
}
