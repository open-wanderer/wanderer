import 'package:tiptap_flutter/tiptap_flutter.dart';

/// A mention as the engine reports it: a link with the class `mention`.
Map<String, dynamic> mention(String handle, {List<String> marks = const []}) =>
    {
      'text': handle,
      'marks': [
        {
          'type': 'link',
          'attrs': {'href': '/profile/@anna', 'class': 'mention'},
        },
        for (final mark in marks) {'type': mark},
      ],
    };

/// The engine's state for one block of [content], each a string or a
/// [mention]. The cursor is at the end unless [cursor] says otherwise.
///
/// Like the engine, this reports text one position later than the selection
/// counts it: the first letter is `pos: 2`, a cursor in front of it `1`.
EditorStatePayload stateOf(
  List<Object> content, {
  int? cursor,
  String type = 'paragraph',
}) {
  var position = 1;
  final nodes = <Map<String, dynamic>>[];
  for (final part in content) {
    final node = part is String ? {'text': part} : part as Map<String, dynamic>;
    final end = position + (node['text'] as String).length;
    nodes.add({'type': 'text', 'pos': position + 1, 'end': end + 1, ...node});
    position = end;
  }
  final at = cursor ?? position;
  return EditorStatePayload.fromJson({
    'doc': {
      'type': 'doc',
      'pos': 0,
      'end': position + 2,
      'content': [
        {'type': type, 'pos': 1, 'end': position + 1, 'content': nodes},
      ],
    },
    'selection': {
      'type': 'text',
      'anchor': at,
      'head': at,
      'from': at,
      'to': at,
      'empty': true,
    },
  });
}
