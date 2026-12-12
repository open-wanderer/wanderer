// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'trail_polyline_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The encoded route line stored with the signed-in account's library copy of
/// [trailId], or null when there is none.
///
/// Trail rows are shared by every account on the device, so the account filter
/// is what keeps another account's private line off the map. Any failure reads
/// as "nothing stored": `objectBoxProvider` throws in a container that does not
/// override it, and a store fault must not break the map.

@ProviderFor(storedTrailPolyline)
final storedTrailPolylineProvider = StoredTrailPolylineFamily._();

/// The encoded route line stored with the signed-in account's library copy of
/// [trailId], or null when there is none.
///
/// Trail rows are shared by every account on the device, so the account filter
/// is what keeps another account's private line off the map. Any failure reads
/// as "nothing stored": `objectBoxProvider` throws in a container that does not
/// override it, and a store fault must not break the map.

final class StoredTrailPolylineProvider
    extends $FunctionalProvider<String?, String?, String?>
    with $Provider<String?> {
  /// The encoded route line stored with the signed-in account's library copy of
  /// [trailId], or null when there is none.
  ///
  /// Trail rows are shared by every account on the device, so the account filter
  /// is what keeps another account's private line off the map. Any failure reads
  /// as "nothing stored": `objectBoxProvider` throws in a container that does not
  /// override it, and a store fault must not break the map.
  StoredTrailPolylineProvider._({
    required StoredTrailPolylineFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'storedTrailPolylineProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$storedTrailPolylineHash();

  @override
  String toString() {
    return r'storedTrailPolylineProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  String? create(Ref ref) {
    final argument = this.argument as String;
    return storedTrailPolyline(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(String? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<String?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is StoredTrailPolylineProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$storedTrailPolylineHash() =>
    r'0e346bd99b662b7d23d6af18e321624a1f702ccb';

/// The encoded route line stored with the signed-in account's library copy of
/// [trailId], or null when there is none.
///
/// Trail rows are shared by every account on the device, so the account filter
/// is what keeps another account's private line off the map. Any failure reads
/// as "nothing stored": `objectBoxProvider` throws in a container that does not
/// override it, and a store fault must not break the map.

final class StoredTrailPolylineFamily extends $Family
    with $FunctionalFamilyOverride<String?, String> {
  StoredTrailPolylineFamily._()
    : super(
        retry: null,
        name: r'storedTrailPolylineProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The encoded route line stored with the signed-in account's library copy of
  /// [trailId], or null when there is none.
  ///
  /// Trail rows are shared by every account on the device, so the account filter
  /// is what keeps another account's private line off the map. Any failure reads
  /// as "nothing stored": `objectBoxProvider` throws in a container that does not
  /// override it, and a store fault must not break the map.

  StoredTrailPolylineProvider call(String trailId) =>
      StoredTrailPolylineProvider._(argument: trailId, from: this);

  @override
  String toString() => r'storedTrailPolylineProvider';
}

/// The route line of [trailId], or null when there is none to draw.
///
/// The stored copy of a library trail comes first, online and offline, without
/// a request. Without a usable stored line the server is asked, but only while
/// online: offline the answer is simply null. A line that does not decode
/// counts as none.

@ProviderFor(trailPolyline)
final trailPolylineProvider = TrailPolylineFamily._();

/// The route line of [trailId], or null when there is none to draw.
///
/// The stored copy of a library trail comes first, online and offline, without
/// a request. Without a usable stored line the server is asked, but only while
/// online: offline the answer is simply null. A line that does not decode
/// counts as none.

final class TrailPolylineProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<Geographic>?>,
          List<Geographic>?,
          FutureOr<List<Geographic>?>
        >
    with
        $FutureModifier<List<Geographic>?>,
        $FutureProvider<List<Geographic>?> {
  /// The route line of [trailId], or null when there is none to draw.
  ///
  /// The stored copy of a library trail comes first, online and offline, without
  /// a request. Without a usable stored line the server is asked, but only while
  /// online: offline the answer is simply null. A line that does not decode
  /// counts as none.
  TrailPolylineProvider._({
    required TrailPolylineFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'trailPolylineProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$trailPolylineHash();

  @override
  String toString() {
    return r'trailPolylineProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<Geographic>?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<Geographic>?> create(Ref ref) {
    final argument = this.argument as String;
    return trailPolyline(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is TrailPolylineProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$trailPolylineHash() => r'e9ed02ea055bc1223b202fc635d35e669d9d1cb7';

/// The route line of [trailId], or null when there is none to draw.
///
/// The stored copy of a library trail comes first, online and offline, without
/// a request. Without a usable stored line the server is asked, but only while
/// online: offline the answer is simply null. A line that does not decode
/// counts as none.

final class TrailPolylineFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<List<Geographic>?>, String> {
  TrailPolylineFamily._()
    : super(
        retry: null,
        name: r'trailPolylineProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The route line of [trailId], or null when there is none to draw.
  ///
  /// The stored copy of a library trail comes first, online and offline, without
  /// a request. Without a usable stored line the server is asked, but only while
  /// online: offline the answer is simply null. A line that does not decode
  /// counts as none.

  TrailPolylineProvider call(String trailId) =>
      TrailPolylineProvider._(argument: trailId, from: this);

  @override
  String toString() => r'trailPolylineProvider';
}
