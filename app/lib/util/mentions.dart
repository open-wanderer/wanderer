/// Mentions are links with the class `mention` whose text is the handle, as
/// written by the web's editor. The server reads the handle from the text, so
/// the text has to stay exactly `@name` or `@name@domain`.
library;

import 'dart:convert';

import 'package:tiptap_flutter/tiptap_flutter.dart';
import 'package:wanderer/models/global_search_models.dart';

/// A mention in the editor's document. [from] and [to] are positions as the
/// engine's selection and commands use them.
typedef MentionRange = ({int from, int to});

/// The `@…` being typed at the cursor. [from] is the position of the `@`,
/// [text] what follows it.
typedef MentionQuery = ({int from, int to, String text});

bool isMentionClass(Object? cssClass) =>
    cssClass is String && cssClass.split(RegExp(r'\s+')).contains('mention');

/// `@name` for people on the own server, `@name@domain` for everyone else.
String actorHandle(ActorSearchResult actor) =>
    '@${actor.preferredUsername}${actor.isLocal ? '' : '@${actor.domain}'}';

/// The HTML the web's editor produces for a mention of [actor].
String mentionHtml(ActorSearchResult actor) {
  final handle = const HtmlEscape().convert(actorHandle(actor));
  return '<a href="/profile/$handle" class="mention">$handle</a>';
}

final _link = RegExp(r'<a\b([^>]*)>(.*?)</a>', dotAll: true);
final _class = RegExp(r'\sclass="([^"]*)"');
final _linkOnlyAttributes = RegExp(r'\s(?:target|rel)="[^"]*"');
final _formatted = RegExp(r'^((?:<\w+>)+)([^<]*)((?:</\w+>)+)$');
final _tag = RegExp(r'<[^>]*>');

/// Turns the engine's version of mentions back into the web's.
///
/// The engine knows them only as links. It gives them a `target`, which makes
/// the web open a new tab, and puts formatting such as bold inside the link,
/// where the server no longer finds the handle.
String normalizeMentionHtml(String html) => html.replaceAllMapped(_link, (m) {
  final attributes = m[1]!;
  if (!isMentionClass(_class.firstMatch(attributes)?[1])) return m[0]!;
  final open = '<a${attributes.replaceAll(_linkOnlyAttributes, '')}>';
  final formatted = _formatted.firstMatch(m[2]!);
  if (formatted != null) {
    return '${formatted[1]}$open${formatted[2]}</a>${formatted[3]}';
  }
  return '$open${m[2]!.replaceAll(_tag, '')}</a>';
});

/// A paragraph, heading or code block, with its text flattened such that
/// `text[i]` sits at document position `from + i`.
class _TextBlock {
  _TextBlock(AnnotatedNode node) : type = node.type, from = node.pos! {
    final buffer = StringBuffer();
    String? openHref;
    for (final child in node.content ?? const <AnnotatedNode>[]) {
      final text = child.text;
      // Other inline nodes, such as line breaks, take up one position.
      final length = text?.length ?? 1;
      final start = from + buffer.length;
      final href = _mentionHref(child);
      if (href != null && href == openHref && mentions.last.to == start) {
        // One mention, split because only part of it is formatted.
        mentions.last = (from: mentions.last.from, to: start + length);
      } else if (href != null) {
        mentions.add((from: start, to: start + length));
      }
      openHref = href;
      // Mentions are blanked out, so their `@` never starts a new one.
      buffer.write(href != null ? '\uFFFC' * length : text ?? '\n');
    }
    this.text = buffer.toString();
  }

  final String type;
  final int from;
  final List<MentionRange> mentions = [];
  late final String text;

  int get to => from + text.length;

  static String? _mentionHref(AnnotatedNode node) {
    for (final mark in node.marks ?? const <MarkData>[]) {
      if (mark.type == MarkType.link &&
          isMentionClass(mark.attrs?[MarkAttr.cssClass])) {
        return '${mark.attrs?[MarkAttr.href]}';
      }
    }
    return null;
  }
}

const _textBlockTypes = {
  NodeType.paragraph,
  NodeType.heading,
  NodeType.codeBlock,
};

_TextBlock? _blockAt(AnnotatedNode? node, int position) {
  if (node == null) return null;
  if (_textBlockTypes.contains(node.type) && node.pos != null) {
    final block = _TextBlock(node);
    return position >= block.from && position <= block.to ? block : null;
  }
  for (final child in node.content ?? const <AnnotatedNode>[]) {
    final block = _blockAt(child, position);
    if (block != null) return block;
  }
  return null;
}

/// The position [position] moves to so that it is not inside a mention.
int outsideMention(AnnotatedNode? doc, int position, {bool before = false}) {
  for (final m in _blockAt(doc, position)?.mentions ?? const []) {
    if (position > m.from && position < m.to) return before ? m.from : m.to;
  }
  return position;
}

/// Whether text typed at the cursor would become part of a mention. The engine
/// extends a link at its end, and also at its start if nothing precedes it.
bool typingExtendsMention(EditorStatePayload? state) {
  final selection = state?.selection;
  if (selection == null || !selection.empty) return false;
  final block = _blockAt(state!.doc, selection.from);
  return block != null &&
      block.mentions.any(
        (m) =>
            (selection.from > m.from && selection.from <= m.to) ||
            (selection.from == m.from && m.from == block.from),
      );
}

/// The range to delete when [count] characters before the cursor go, or null
/// if that touches no mention. A mention is always deleted as a whole.
MentionRange? deletionWithMention(EditorStatePayload? state, int count) {
  final selection = state?.selection;
  if (selection == null || !selection.empty) return null;
  final to = selection.from;
  final block = _blockAt(state!.doc, to);
  if (block == null || to - count < block.from) return null;
  var from = to - count;
  final touched = block.mentions.where((m) => m.from < to && m.to > from);
  if (touched.isEmpty) return null;
  if (touched.first.from < from) from = touched.first.from;
  return (from: from, to: to);
}

// An `@` inside a word belongs to an email address.
final _query = RegExp(
  r'''(?:^|[\s\uFFFC("'\[“„«])(@([^\s@\uFFFC]*(?:@[^\s@\uFFFC]*)?))$''',
);

/// The mention being typed at the cursor, if any.
MentionQuery? mentionQueryAt(EditorStatePayload? state) {
  final selection = state?.selection;
  if (selection == null || !selection.empty) return null;
  final block = _blockAt(state!.doc, selection.from);
  if (block == null || block.type == NodeType.codeBlock) return null;
  final match = _query.firstMatch(
    block.text.substring(0, selection.from - block.from),
  );
  if (match == null) return null;
  return (
    from: selection.from - match[1]!.length,
    to: selection.from,
    text: match[2]!,
  );
}

/// The characters on both sides of the cursor, null at the edges of its block.
({String? before, String? after}) charactersAtCursor(
  EditorStatePayload? state,
) {
  final selection = state?.selection;
  final block = selection == null ? null : _blockAt(state!.doc, selection.from);
  if (block == null) return (before: null, after: null);
  final offset = selection!.from - block.from;
  return (
    before: offset > 0 ? block.text[offset - 1] : null,
    after: offset < block.text.length ? block.text[offset] : null,
  );
}

/// The handle of the profile a link in someone's text leads to, or null if it
/// is an ordinary link.
///
/// [contentDomain] is the domain of the server the text was written on, if
/// that is not the own one: a handle without a domain means someone there.
String? profileHandleFromLink(
  String href, {
  String? cssClass,
  String? contentDomain,
}) {
  final uri = Uri.tryParse(href);
  if (uri == null) return null;
  final remote = uri.hasAuthority;
  if (remote && !isMentionClass(cssClass)) return null;

  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final String name;
  switch (segments) {
    case ['profile', final handle] when handle.length > 1:
      name = handle;
    // Mastodon and most others.
    case [final handle] when remote && handle.length > 1 && handle[0] == '@':
      name = handle;
    default:
      return null;
  }
  final handle = name.startsWith('@') ? name : '@$name';
  final domain = remote ? uri.authority : contentDomain;
  if (handle.indexOf('@', 1) > 0 || domain == null || domain.isEmpty) {
    return handle;
  }
  return '$handle@$domain';
}
