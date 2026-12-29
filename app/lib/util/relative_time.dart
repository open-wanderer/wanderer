import 'package:flutter/widgets.dart';
import 'package:timeago/timeago.dart' as timeago;

/// The app's languages that `timeago` can speak. Its registry holds only
/// English and Spanish until the others are added; a language missing here,
/// such as Basque, falls back to English.
final Map<String, timeago.LookupMessages> _messages = {
  'ca': timeago.CaMessages(),
  'cs': timeago.CsMessages(),
  'de': timeago.DeMessages(),
  'es': timeago.EsMessages(),
  'fr': timeago.FrMessages(),
  'hu': timeago.HuMessages(),
  'it': timeago.ItMessages(),
  'nl': timeago.NlMessages(),
  'no': timeago.NbNoMessages(),
  'pl': timeago.PlMessages(),
  'pt': timeago.PtBrMessages(),
  'ru': timeago.RuMessages(),
  'zh': timeago.ZhCnMessages(),
};

final Set<String> _registered = {};

/// How long ago [date] was, in the language of [locale].
String formatTimeAgo(DateTime date, Locale locale) {
  final language = locale.languageCode;
  final messages = _messages[language];
  if (messages != null && _registered.add(language)) {
    timeago.setLocaleMessages(language, messages);
  }
  return timeago.format(date, locale: messages == null ? 'en' : language);
}
