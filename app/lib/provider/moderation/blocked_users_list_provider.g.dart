// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'blocked_users_list_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The users the signed-in account blocked, newest block first, page by page.
///
/// The screen has its own list instead of reading the block set: the set is
/// complete or missing, while this list opens with the first page and works
/// when the set could not be loaded. The set only tells it who left or joined.

@ProviderFor(BlockedUsersList)
final blockedUsersListProvider = BlockedUsersListProvider._();

/// The users the signed-in account blocked, newest block first, page by page.
///
/// The screen has its own list instead of reading the block set: the set is
/// complete or missing, while this list opens with the first page and works
/// when the set could not be loaded. The set only tells it who left or joined.
final class BlockedUsersListProvider
    extends $AsyncNotifierProvider<BlockedUsersList, BlockedUsersListState> {
  /// The users the signed-in account blocked, newest block first, page by page.
  ///
  /// The screen has its own list instead of reading the block set: the set is
  /// complete or missing, while this list opens with the first page and works
  /// when the set could not be loaded. The set only tells it who left or joined.
  BlockedUsersListProvider._()
    : super(
        from: null,
        argument: null,
        retry: blockedUsersListRetry,
        name: r'blockedUsersListProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$blockedUsersListHash();

  @$internal
  @override
  BlockedUsersList create() => BlockedUsersList();
}

String _$blockedUsersListHash() => r'659905152e6343d276cdf7be8ed86fc16a403757';

/// The users the signed-in account blocked, newest block first, page by page.
///
/// The screen has its own list instead of reading the block set: the set is
/// complete or missing, while this list opens with the first page and works
/// when the set could not be loaded. The set only tells it who left or joined.

abstract class _$BlockedUsersList
    extends $AsyncNotifier<BlockedUsersListState> {
  FutureOr<BlockedUsersListState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<AsyncValue<BlockedUsersListState>, BlockedUsersListState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<BlockedUsersListState>,
                BlockedUsersListState
              >,
              AsyncValue<BlockedUsersListState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
