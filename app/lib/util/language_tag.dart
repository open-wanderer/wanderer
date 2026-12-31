import 'package:flutter/widgets.dart';
import 'package:wanderer/i18n/app_localizations.dart';

/// The language part of a tag, such as `de` of `de-DE`. Norwegian is `no` in
/// the app and `nb` for Valhalla and most voices.
String _language(String tag) {
  final language = tag.split(RegExp('[-_]')).first.toLowerCase();
  return language == 'nb' ? 'no' : language;
}

/// Whether two tags name the same language, wherever it is spoken.
bool sameLanguage(String a, String b) => _language(a) == _language(b);

/// The language the app is shown in with [setting] chosen, or null for the
/// phone's languages. Resolved the way `MaterialApp` does it.
String appLanguage(Locale? setting) => basicLocaleListResolution(
  setting == null
      ? WidgetsBinding.instance.platformDispatcher.locales
      : [setting],
  AppLocalizations.supportedLocales,
).languageCode;

/// What Valhalla calls the app's languages. It has nothing for Basque.
const _valhallaTags = {
  'ca': 'ca-ES',
  'cs': 'cs-CZ',
  'de': 'de-DE',
  'en': 'en-US',
  'es': 'es-ES',
  'fr': 'fr-FR',
  'hu': 'hu-HU',
  'it': 'it-IT',
  'nl': 'nl-NL',
  'no': 'nb-NO',
  'pl': 'pl-PL',
  'pt': 'pt-PT',
  'ru': 'ru-RU',
  'zh': 'zh-CN',
};

/// The tag Valhalla has for [language], or null if it has none.
String? valhallaLanguage(String language) => _valhallaTags[_language(language)];

/// The tags to look for a voice of [language] with, best first.
List<String> voiceTags(String language, List<Locale> phoneLocales) {
  final bare = _language(language);
  return {
    // The accent the user has chosen for their phone.
    for (final locale in phoneLocales)
      if (locale.countryCode != null && sameLanguage(locale.languageCode, bare))
        '${locale.languageCode}-${locale.countryCode}',
    // Without it, a bare `fr` or `pt` can get the Canadian or Brazilian voice.
    ?valhallaLanguage(bare),
    // iOS has no voice called `no`.
    bare == 'no' ? 'nb' : bare,
  }.toList();
}
