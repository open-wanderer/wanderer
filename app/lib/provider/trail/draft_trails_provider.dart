import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:wanderer/models/trail.dart';
import 'package:wanderer/provider/objectbox_store_provider.dart';
import 'package:wanderer/provider/trail/trail_library_provider.dart';
import 'package:wanderer/store/current_account.dart';
import 'package:wanderer/store/local_trail_store.dart';

part 'draft_trails_provider.g.dart';

/// The signed-in account's drafts: finished recordings on this device that the
/// user has neither saved nor uploaded yet. The library screen is the only
/// list that shows them.
///
/// Watches [trailLibraryProvider] only to be re-read with it: every write that
/// creates, promotes or deletes a draft already invalidates the library, and so
/// does an account switch.
@riverpod
List<Trail> draftTrails(Ref ref) {
  ref.watch(trailLibraryProvider);

  final store = ref.watch(objectBoxProvider);
  final accountId = currentAccountId(store);
  if (accountId == null) return const [];

  return readOwnDraftTrails(store, accountId: accountId);
}
