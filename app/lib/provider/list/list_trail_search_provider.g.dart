// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'list_trail_search_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Trails to add to a list, narrowed by the filter [kListTrailFilterId]: the
/// user's own for an empty query, otherwise matches among their own and all
/// public trails.

@ProviderFor(ListTrailSearch)
final listTrailSearchProvider = ListTrailSearchFamily._();

/// Trails to add to a list, narrowed by the filter [kListTrailFilterId]: the
/// user's own for an empty query, otherwise matches among their own and all
/// public trails.
final class ListTrailSearchProvider
    extends $AsyncNotifierProvider<ListTrailSearch, ListTrailSearchState> {
  /// Trails to add to a list, narrowed by the filter [kListTrailFilterId]: the
  /// user's own for an empty query, otherwise matches among their own and all
  /// public trails.
  ListTrailSearchProvider._({
    required ListTrailSearchFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'listTrailSearchProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$listTrailSearchHash();

  @override
  String toString() {
    return r'listTrailSearchProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  ListTrailSearch create() => ListTrailSearch();

  @override
  bool operator ==(Object other) {
    return other is ListTrailSearchProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$listTrailSearchHash() => r'ee887856f2d776eed3fdef129ec13ef8477606cb';

/// Trails to add to a list, narrowed by the filter [kListTrailFilterId]: the
/// user's own for an empty query, otherwise matches among their own and all
/// public trails.

final class ListTrailSearchFamily extends $Family
    with
        $ClassFamilyOverride<
          ListTrailSearch,
          AsyncValue<ListTrailSearchState>,
          ListTrailSearchState,
          FutureOr<ListTrailSearchState>,
          String
        > {
  ListTrailSearchFamily._()
    : super(
        retry: null,
        name: r'listTrailSearchProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Trails to add to a list, narrowed by the filter [kListTrailFilterId]: the
  /// user's own for an empty query, otherwise matches among their own and all
  /// public trails.

  ListTrailSearchProvider call(String query) =>
      ListTrailSearchProvider._(argument: query, from: this);

  @override
  String toString() => r'listTrailSearchProvider';
}

/// Trails to add to a list, narrowed by the filter [kListTrailFilterId]: the
/// user's own for an empty query, otherwise matches among their own and all
/// public trails.

abstract class _$ListTrailSearch extends $AsyncNotifier<ListTrailSearchState> {
  late final _$args = ref.$arg as String;
  String get query => _$args;

  FutureOr<ListTrailSearchState> build(String query);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref
            as $Ref<AsyncValue<ListTrailSearchState>, ListTrailSearchState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<
                AsyncValue<ListTrailSearchState>,
                ListTrailSearchState
              >,
              AsyncValue<ListTrailSearchState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
