import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/list/list_search_provider.dart';
import 'package:wanderer/provider/moderation/block_set_change.dart';
import 'package:wanderer/provider/moderation/blocked_users_provider.dart';
import 'package:wanderer/provider/profile/follow_provider.dart';
import 'package:wanderer/provider/profile/profile_counts_provider.dart';
import 'package:wanderer/provider/profile/profile_feed_provider.dart';
import 'package:wanderer/provider/profile/profile_follows_provider.dart';
import 'package:wanderer/provider/profile/profile_lists_provider.dart';
import 'package:wanderer/provider/profile/profile_provider.dart';
import 'package:wanderer/provider/profile/profile_trails_provider.dart';
import 'package:wanderer/provider/trail/comment_provider.dart';
import 'package:wanderer/provider/trail/list_provider.dart';
import 'package:wanderer/provider/trail/summit_log_provider.dart';
import 'package:wanderer/provider/trail/trail_search_provider.dart';

part 'block_refetch_provider.g.dart';

/// Decides what is loaded again when the block set changes. It holds no value;
/// the app keeps it active for the whole session.
///
/// Only a real difference between two states of one account counts, so the
/// first load of the set, a refresh that finds the same users and an account
/// switch load nothing. A provider that nobody uses is not built by an
/// invalidation, and invalidating a family reaches every member that is in
/// use.
///
/// Lists that are paged by the server are loaded again on every change, so
/// their pages and counts match the server. Everything else the server hides
/// for a blocked user is hidden by the screen itself when the user is blocked,
/// because a reload that fails would replace content that is right with an
/// error page. It is loaded again when somebody is unblocked, because the app
/// does not hold what the server held back.
@Riverpod(keepAlive: true)
void blockRefetch(Ref ref) {
  ref.listen(blockedUsersProvider, (previous, next) {
    final change = blockSetChange(previous, next);
    if (change == null) return;

    ref.invalidate(listSearchProvider);
    ref.invalidate(trailSearchProvider);
    ref.invalidate(profileFollowsProvider);
    ref.invalidate(ownProfileProvider);

    if (change.removed.isEmpty) return;

    ref.invalidate(commentProvider);
    ref.invalidate(summitLogListProvider);
    ref.invalidate(listProvider);
    ref.invalidate(profileProvider);
    ref.invalidate(profileCountsProvider);
    ref.invalidate(followProvider);
    ref.invalidate(profileFeedProvider);
    ref.invalidate(profileListsProvider);
    ref.invalidate(profileTrailsProvider);
  });
}
