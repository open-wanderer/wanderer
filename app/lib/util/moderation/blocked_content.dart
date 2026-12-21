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
