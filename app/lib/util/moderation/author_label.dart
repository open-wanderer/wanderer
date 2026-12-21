import 'package:wanderer/models/actor.dart';
import 'package:wanderer/util/format.dart';

/// The author of a card as written in it: the display name followed by the
/// handle in brackets, for example `Bob (@bob@other.example)`.
String authorLabel(Actor author) =>
    '${author.username} (${actorHandle(author.preferredUsername, author.domain)})';

/// The actor id of the author of a record, from the expanded actor when the
/// server sent it and else from the plain author field. Null when neither
/// names an actor; the field holds the all-zero placeholder for a record
/// without an author.
String? authorIdOf(Actor? expanded, String field) {
  if (expanded != null && expanded.id.isNotEmpty) return expanded.id;
  if (field.isEmpty || field == '000000000000000') return null;
  return field;
}
