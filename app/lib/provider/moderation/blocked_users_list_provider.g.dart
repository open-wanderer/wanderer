// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'blocked_users_list_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The users the signed-in account blocked, newest block first, page by page.
///
/// The list opens with the first page. After a block or unblock made anywhere
/// in the app, the pages it holds are loaded again.

@ProviderFor(BlockedUsersList)
final blockedUsersListProvider = BlockedUsersListProvider._();

/// The users the signed-in account blocked, newest block first, page by page.
///
/// The list opens with the first page. After a block or unblock made anywhere
/// in the app, the pages it holds are loaded again.
final class BlockedUsersListProvider
    extends $AsyncNotifierProvider<BlockedUsersList, BlockedUsersListState> {
  /// The users the signed-in account blocked, newest block first, page by page.
  ///
  /// The list opens with the first page. After a block or unblock made anywhere
  /// in the app, the pages it holds are loaded again.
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

String _$blockedUsersListHash() => r'9f0bd1e5edfa151e1fb6a3c98141881541e93e5d';

/// The users the signed-in account blocked, newest block first, page by page.
///
/// The list opens with the first page. After a block or unblock made anywhere
/// in the app, the pages it holds are loaded again.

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
