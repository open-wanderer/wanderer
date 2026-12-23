import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/provider/list/list_search_provider.dart';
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

part 'content_refresh_provider.g.dart';

/// The signal that open screens load what they show again. A block or unblock
/// made in the app and the return to the foreground raise it; the number only
/// tells that it fired.
@Riverpod(keepAlive: true)
class ContentRefresh extends _$ContentRefresh {
  @override
  int build() => 0;

  void reload() => state++;
}

/// Loads what open screens show again whenever [ContentRefresh] fires. It
/// holds no value; the app keeps it active for the whole session.
///
/// Invalidating a family reaches every member that is in use, and a provider
/// that nobody uses is not built by an invalidation. A provider that holds an
/// answer keeps it while the new one is on its way and when it fails, so a
/// screen shows what it had until the server's answer replaces it.
@Riverpod(keepAlive: true)
void contentRefetch(Ref ref) {
  ref.listen(contentRefreshProvider, (previous, next) {
    ref.invalidate(listSearchProvider);
    ref.invalidate(trailSearchProvider);
    ref.invalidate(profileFollowsProvider);
    ref.invalidate(ownProfileProvider);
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
