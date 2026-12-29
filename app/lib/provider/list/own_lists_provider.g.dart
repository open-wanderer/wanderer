// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'own_lists_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Every list the user wrote, by name, with the ids of its trails.
///
/// Read from the database rather than the search index, which lags behind and
/// does not know the trails.

@ProviderFor(OwnLists)
final ownListsProvider = OwnListsProvider._();

/// Every list the user wrote, by name, with the ids of its trails.
///
/// Read from the database rather than the search index, which lags behind and
/// does not know the trails.
final class OwnListsProvider
    extends $AsyncNotifierProvider<OwnLists, List<WandererList>> {
  /// Every list the user wrote, by name, with the ids of its trails.
  ///
  /// Read from the database rather than the search index, which lags behind and
  /// does not know the trails.
  OwnListsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ownListsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ownListsHash();

  @$internal
  @override
  OwnLists create() => OwnLists();
}

String _$ownListsHash() => r'dc470e2e6f5670e2e7a76e2877b8019329617404';

/// Every list the user wrote, by name, with the ids of its trails.
///
/// Read from the database rather than the search index, which lags behind and
/// does not know the trails.

abstract class _$OwnLists extends $AsyncNotifier<List<WandererList>> {
  FutureOr<List<WandererList>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<List<WandererList>>, List<WandererList>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<WandererList>>, List<WandererList>>,
              AsyncValue<List<WandererList>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
