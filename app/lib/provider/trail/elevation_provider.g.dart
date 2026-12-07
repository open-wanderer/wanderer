// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'elevation_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Asks the server which correction [id] of [collection] (`trails` or
/// `summit_logs`) allows.
///
/// Any failure reads as [ElevationState.unavailable]. That includes the 404 of
/// a server that predates the elevation routes, so the menu items simply stay
/// hidden there and the minimum server version does not have to move.

@ProviderFor(elevationState)
final elevationStateProvider = ElevationStateFamily._();

/// Asks the server which correction [id] of [collection] (`trails` or
/// `summit_logs`) allows.
///
/// Any failure reads as [ElevationState.unavailable]. That includes the 404 of
/// a server that predates the elevation routes, so the menu items simply stay
/// hidden there and the minimum server version does not have to move.

final class ElevationStateProvider
    extends
        $FunctionalProvider<
          AsyncValue<ElevationState>,
          ElevationState,
          FutureOr<ElevationState>
        >
    with $FutureModifier<ElevationState>, $FutureProvider<ElevationState> {
  /// Asks the server which correction [id] of [collection] (`trails` or
  /// `summit_logs`) allows.
  ///
  /// Any failure reads as [ElevationState.unavailable]. That includes the 404 of
  /// a server that predates the elevation routes, so the menu items simply stay
  /// hidden there and the minimum server version does not have to move.
  ElevationStateProvider._({
    required ElevationStateFamily super.from,
    required (String, String) super.argument,
  }) : super(
         retry: null,
         name: r'elevationStateProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$elevationStateHash();

  @override
  String toString() {
    return r'elevationStateProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<ElevationState> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ElevationState> create(Ref ref) {
    final argument = this.argument as (String, String);
    return elevationState(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is ElevationStateProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$elevationStateHash() => r'a5a098eecfaa35d0442db590155880045e6ecf8a';

/// Asks the server which correction [id] of [collection] (`trails` or
/// `summit_logs`) allows.
///
/// Any failure reads as [ElevationState.unavailable]. That includes the 404 of
/// a server that predates the elevation routes, so the menu items simply stay
/// hidden there and the minimum server version does not have to move.

final class ElevationStateFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<ElevationState>, (String, String)> {
  ElevationStateFamily._()
    : super(
        retry: null,
        name: r'elevationStateProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Asks the server which correction [id] of [collection] (`trails` or
  /// `summit_logs`) allows.
  ///
  /// Any failure reads as [ElevationState.unavailable]. That includes the 404 of
  /// a server that predates the elevation routes, so the menu items simply stay
  /// hidden there and the minimum server version does not have to move.

  ElevationStateProvider call(String collection, String id) =>
      ElevationStateProvider._(argument: (collection, id), from: this);

  @override
  String toString() => r'elevationStateProvider';
}
