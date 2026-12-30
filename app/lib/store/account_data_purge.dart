/// The single sanctioned account-scoped purge, run at both account-change
/// chokepoints (`Auth.logout()` and a detected account switch in
/// `Auth._updateUserEntity`).
///
/// The invariant this enforces is that **no other account's content is
/// reachable** after a switch — NOT that no other account's bytes remain.
/// Those are different goals, and an earlier revision chased the wrong one:
/// it deleted the whole offline library on logout, so signing out of account
/// A and back in destroyed every trail A had downloaded. For an offline-first
/// app that is a worse failure than the on-device forensic exposure it was
/// guarding against, which nobody asked for.
///
/// So the library is now SCOPED rather than deleted: `TrailEntity` carries
/// `savedByUserIds`, and every read path filters on the signed-in account
/// (see `trail_library_provider.dart`, `trail_provider.dart`,
/// `launch_navigation.dart`). This purge only clears rows that
/// are cheap to refetch and hold no durable user work.
library;

import 'package:objectbox/objectbox.dart';
import 'package:wanderer/entities/active_navigation_entity.dart';
import 'package:wanderer/entities/settings_entity.dart';

/// Pure switch predicate: whether the incoming user id requires a purge of
/// the previous account's local data.
///
/// A `null` [cachedUserId] is NOT a purge trigger — a first login on a
/// clean install has nothing to purge, and purging there would delete
/// nothing.
bool shouldPurgeForIncomingUser(String? cachedUserId, String incomingUserId) {
  return cachedUserId != null && cachedUserId != incomingUserId;
}

/// Clears the ObjectBox boxes that are cheap to refetch and hold no durable
/// user work: `SettingsEntity` and `ActiveNavigationEntity`.
///
/// Deliberately NOT cleared:
/// - `TrailEntity`/`WaypointEntity` — the offline library. Downloaded trails
///   are durable user work and must survive an account switch; they are hidden
///   from other accounts by `TrailEntity.savedByUserIds` membership, not by
///   deletion.
/// - `ActorEntity` — backs `TrailEntity.author`. Clearing it while keeping
///   trails would strand every kept trail's author (ObjectBox does not cascade
///   a `ToOne`), and it only caches public actor data anyway.
/// - `UserEntity` — the `Auth` notifier owns that box and clears it at both of
///   its own call sites.
///
/// `SettingsEntity` is per-account server state, refetched on the next login
/// via `updateFromServer`. `ActiveNavigationEntity` is a deliberately
/// ephemeral in-progress session.
///
/// Best-effort (mirrors `active_navigation_store.dart`'s discipline): the
/// whole transaction is wrapped in try/catch and this function never
/// throws.
void purgeAccountScopedBoxes(Store store) {
  try {
    store.runInTransaction(TxMode.write, () {
      store.box<SettingsEntity>().removeAll();
      store.box<ActiveNavigationEntity>().removeAll();
    });
  } catch (_) {
    // Best-effort — a failed purge transaction must never crash the caller.
  }
}
