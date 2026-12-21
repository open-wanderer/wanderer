import 'package:wanderer/models/search_history_item.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';

/// The [items] whose author is not blocked.
///
/// Authors are matched by actor id. An item without an author id is never
/// treated as blocked, and an empty block set returns [items] itself. Items by
/// [revealedAuthorId] are kept even when that author is blocked.
List<T> withoutBlockedAuthors<T>(
  List<T> items,
  BlockedUsersState blocks,
  String? Function(T item) authorOf, {
  String? revealedAuthorId,
}) {
  if (blocks.byActorId.isEmpty) return items;
  return [
    for (final item in items)
      if (!_isHidden(authorOf(item), blocks, revealedAuthorId)) item,
  ];
}

bool _isHidden(String? author, BlockedUsersState blocks, String? revealed) =>
    author != null && author != revealed && blocks.contains(author);

/// What a screen for one author's content shows.
enum BlockedView {
  /// The content itself.
  content,

  /// Nothing yet: the block set is still loading.
  waiting,

  /// The notice that the author is blocked.
  notice,
}

/// Decides from the block set whether a screen shows the content of
/// [authorId] or the notice in its place.
///
/// The server still answers a request for a blocked author's content, so the
/// answer never counts. Content the viewer wrote, content on this device
/// ([isDownloaded]) and content the viewer asked to see ([isRevealed]) are
/// shown whatever the set holds. A set that could not be loaded counts as
/// empty.
BlockedView showsBlockedNotice({
  required BlockedUsersState blocks,
  required String? authorId,
  required String? ownActorId,
  required bool isRevealed,
  bool isDownloaded = false,
}) {
  if (authorId == null || authorId.isEmpty) return BlockedView.content;
  if (authorId == ownActorId || isDownloaded || isRevealed) {
    return BlockedView.content;
  }
  if (blocks.isLoading) return BlockedView.waiting;
  return blocks.contains(authorId) ? BlockedView.notice : BlockedView.content;
}

/// The actor id a route carries in its `extra` for a screen that shows a
/// blocked user's items the viewer chose to see. Anything else, including a
/// missing `extra`, means nothing is revealed.
String? revealedActorIdOf(Object? extra) => extra is String ? extra : null;

/// The search history without the entries of blocked users. The stored
/// history is not touched, so the entries return when the user is unblocked.
List<SearchHistoryItem> historyWithoutBlocked(
  List<SearchHistoryItem> items,
  BlockedUsersState blocks,
) {
  if (blocks.byActorId.isEmpty) return items;
  return [
    for (final item in items)
      if (!_isHidden(_authorOf(item), blocks, null)) item,
  ];
}

String? _authorOf(SearchHistoryItem item) => switch (item) {
  TrailHistoryItem(:final trail) => trail.author,
  ListHistoryItem(:final list) => list.author,
  ActorHistoryItem(:final actor) => actor.id,
  LocationHistoryItem() => null,
};
