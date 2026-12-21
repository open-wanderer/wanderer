// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'block_refetch_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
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

@ProviderFor(blockRefetch)
final blockRefetchProvider = BlockRefetchProvider._();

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

final class BlockRefetchProvider extends $FunctionalProvider<void, void, void>
    with $Provider<void> {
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
  BlockRefetchProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'blockRefetchProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$blockRefetchHash();

  @$internal
  @override
  $ProviderElement<void> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  void create(Ref ref) {
    return blockRefetch(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$blockRefetchHash() => r'dd8b7ae25fca12f08f3d7ea0b05ed287f9db0c9d';
