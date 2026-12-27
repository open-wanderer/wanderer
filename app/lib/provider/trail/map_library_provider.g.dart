// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'map_library_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The filtered library, indexed for clustering.
///
/// Rebuilt only when the library or the filter changes; a new viewport only
/// re-queries it (see [mapLibraryView]). The account scope comes from
/// [trailLibraryProvider], which is empty while nobody is signed in; the
/// store is never read here.

@ProviderFor(mapLibraryIndex)
final mapLibraryIndexProvider = MapLibraryIndexFamily._();

/// The filtered library, indexed for clustering.
///
/// Rebuilt only when the library or the filter changes; a new viewport only
/// re-queries it (see [mapLibraryView]). The account scope comes from
/// [trailLibraryProvider], which is empty while nobody is signed in; the
/// store is never read here.

final class MapLibraryIndexProvider
    extends
        $FunctionalProvider<
          LibraryTrailIndex?,
          LibraryTrailIndex?,
          LibraryTrailIndex?
        >
    with $Provider<LibraryTrailIndex?> {
  /// The filtered library, indexed for clustering.
  ///
  /// Rebuilt only when the library or the filter changes; a new viewport only
  /// re-queries it (see [mapLibraryView]). The account scope comes from
  /// [trailLibraryProvider], which is empty while nobody is signed in; the
  /// store is never read here.
  MapLibraryIndexProvider._({
    required MapLibraryIndexFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'mapLibraryIndexProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mapLibraryIndexHash();

  @override
  String toString() {
    return r'mapLibraryIndexProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<LibraryTrailIndex?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  LibraryTrailIndex? create(Ref ref) {
    final argument = this.argument as String;
    return mapLibraryIndex(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LibraryTrailIndex? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LibraryTrailIndex?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MapLibraryIndexProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mapLibraryIndexHash() => r'767cf2881b6490f4545ad9bceece3b4bbc97e9aa';

/// The filtered library, indexed for clustering.
///
/// Rebuilt only when the library or the filter changes; a new viewport only
/// re-queries it (see [mapLibraryView]). The account scope comes from
/// [trailLibraryProvider], which is empty while nobody is signed in; the
/// store is never read here.

final class MapLibraryIndexFamily extends $Family
    with $FunctionalFamilyOverride<LibraryTrailIndex?, String> {
  MapLibraryIndexFamily._()
    : super(
        retry: null,
        name: r'mapLibraryIndexProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The filtered library, indexed for clustering.
  ///
  /// Rebuilt only when the library or the filter changes; a new viewport only
  /// re-queries it (see [mapLibraryView]). The account scope comes from
  /// [trailLibraryProvider], which is empty while nobody is signed in; the
  /// store is never read here.

  MapLibraryIndexProvider call(String filterId) =>
      MapLibraryIndexProvider._(argument: filterId, from: this);

  @override
  String toString() => r'mapLibraryIndexProvider';
}

/// What the library shows in the area the map currently displays, or null
/// while the area or the filter is not known yet.

@ProviderFor(mapLibraryView)
final mapLibraryViewProvider = MapLibraryViewFamily._();

/// What the library shows in the area the map currently displays, or null
/// while the area or the filter is not known yet.

final class MapLibraryViewProvider
    extends
        $FunctionalProvider<
          LibraryTrailView?,
          LibraryTrailView?,
          LibraryTrailView?
        >
    with $Provider<LibraryTrailView?> {
  /// What the library shows in the area the map currently displays, or null
  /// while the area or the filter is not known yet.
  MapLibraryViewProvider._({
    required MapLibraryViewFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'mapLibraryViewProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$mapLibraryViewHash();

  @override
  String toString() {
    return r'mapLibraryViewProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<LibraryTrailView?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  LibraryTrailView? create(Ref ref) {
    final argument = this.argument as String;
    return mapLibraryView(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(LibraryTrailView? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<LibraryTrailView?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MapLibraryViewProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$mapLibraryViewHash() => r'd54494eb9b0f0f24c6af49439258b72e837df2c3';

/// What the library shows in the area the map currently displays, or null
/// while the area or the filter is not known yet.

final class MapLibraryViewFamily extends $Family
    with $FunctionalFamilyOverride<LibraryTrailView?, String> {
  MapLibraryViewFamily._()
    : super(
        retry: null,
        name: r'mapLibraryViewProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// What the library shows in the area the map currently displays, or null
  /// while the area or the filter is not known yet.

  MapLibraryViewProvider call(String filterId) =>
      MapLibraryViewProvider._(argument: filterId, from: this);

  @override
  String toString() => r'mapLibraryViewProvider';
}
