// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'blocked_users_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The users the signed-in account blocked.
///
/// The server still answers requests for a blocked author's trail, list or
/// profile, so the app decides from this set what to show in their place.
/// Listeners compare the actor ids of the previous and the next state to see
/// what changed.
///
/// A notifier instance survives a rebuild, and `ref.mounted` is true again
/// afterwards, so the generation counter is what tells an answer meant for the
/// previous account from one for the current account.

@ProviderFor(BlockedUsers)
final blockedUsersProvider = BlockedUsersProvider._();

/// The users the signed-in account blocked.
///
/// The server still answers requests for a blocked author's trail, list or
/// profile, so the app decides from this set what to show in their place.
/// Listeners compare the actor ids of the previous and the next state to see
/// what changed.
///
/// A notifier instance survives a rebuild, and `ref.mounted` is true again
/// afterwards, so the generation counter is what tells an answer meant for the
/// previous account from one for the current account.
final class BlockedUsersProvider
    extends $NotifierProvider<BlockedUsers, BlockedUsersState> {
  /// The users the signed-in account blocked.
  ///
  /// The server still answers requests for a blocked author's trail, list or
  /// profile, so the app decides from this set what to show in their place.
  /// Listeners compare the actor ids of the previous and the next state to see
  /// what changed.
  ///
  /// A notifier instance survives a rebuild, and `ref.mounted` is true again
  /// afterwards, so the generation counter is what tells an answer meant for the
  /// previous account from one for the current account.
  BlockedUsersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'blockedUsersProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$blockedUsersHash();

  @$internal
  @override
  BlockedUsers create() => BlockedUsers();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(BlockedUsersState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<BlockedUsersState>(value),
    );
  }
}

String _$blockedUsersHash() => r'f02aca8abc5054729502681c6ec7a5f01c9993ab';

/// The users the signed-in account blocked.
///
/// The server still answers requests for a blocked author's trail, list or
/// profile, so the app decides from this set what to show in their place.
/// Listeners compare the actor ids of the previous and the next state to see
/// what changed.
///
/// A notifier instance survives a rebuild, and `ref.mounted` is true again
/// afterwards, so the generation counter is what tells an answer meant for the
/// previous account from one for the current account.

abstract class _$BlockedUsers extends $Notifier<BlockedUsersState> {
  BlockedUsersState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<BlockedUsersState, BlockedUsersState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<BlockedUsersState, BlockedUsersState>,
              BlockedUsersState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
