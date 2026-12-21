import 'package:wanderer/provider/moderation/blocked_users_provider.dart';

/// The users that entered or left the block set between two states.
class BlockSetChange {
  final Set<String> added;
  final Set<String> removed;

  const BlockSetChange({required this.added, required this.removed});
}

/// The difference between two states of the block set that a screen has to
/// react to, or null when there is none.
///
/// Nothing counts when the set was not there before, when the account
/// changed, when the first load of the set ended (answers the server gave
/// before that already left blocked users out) or when the users are the
/// same.
BlockSetChange? blockSetChange(
  BlockedUsersState? previous,
  BlockedUsersState next,
) {
  if (previous == null || previous.accountId != next.accountId) return null;
  if (previous.isLoading && !next.isLoading) return null;

  final before = previous.actorIds;
  final after = next.actorIds;
  final added = after.difference(before);
  final removed = before.difference(after);
  if (added.isEmpty && removed.isEmpty) return null;
  return BlockSetChange(added: added, removed: removed);
}
