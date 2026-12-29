// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'profile_counts_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The number of trails and lists of the actor [actorId].
///
/// This server stores only the trails and lists of a remote actor that someone
/// here has opened or received, so for a profile on another instance
/// [remoteHandle] is set and the profile routes ask that instance. They answer
/// from the search index, which stops counting at 1000; the records counted
/// for a local actor have no such limit.

@ProviderFor(profileCounts)
final profileCountsProvider = ProfileCountsFamily._();

/// The number of trails and lists of the actor [actorId].
///
/// This server stores only the trails and lists of a remote actor that someone
/// here has opened or received, so for a profile on another instance
/// [remoteHandle] is set and the profile routes ask that instance. They answer
/// from the search index, which stops counting at 1000; the records counted
/// for a local actor have no such limit.

final class ProfileCountsProvider
    extends
        $FunctionalProvider<
          AsyncValue<ProfileCounts>,
          ProfileCounts,
          FutureOr<ProfileCounts>
        >
    with $FutureModifier<ProfileCounts>, $FutureProvider<ProfileCounts> {
  /// The number of trails and lists of the actor [actorId].
  ///
  /// This server stores only the trails and lists of a remote actor that someone
  /// here has opened or received, so for a profile on another instance
  /// [remoteHandle] is set and the profile routes ask that instance. They answer
  /// from the search index, which stops counting at 1000; the records counted
  /// for a local actor have no such limit.
  ProfileCountsProvider._({
    required ProfileCountsFamily super.from,
    required (String, {String? remoteHandle}) super.argument,
  }) : super(
         retry: null,
         name: r'profileCountsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileCountsHash();

  @override
  String toString() {
    return r'profileCountsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<ProfileCounts> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ProfileCounts> create(Ref ref) {
    final argument = this.argument as (String, {String? remoteHandle});
    return profileCounts(ref, argument.$1, remoteHandle: argument.remoteHandle);
  }

  @override
  bool operator ==(Object other) {
    return other is ProfileCountsProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileCountsHash() => r'97fd66b60326db1832f8cd02b84c93ed4b0563e8';

/// The number of trails and lists of the actor [actorId].
///
/// This server stores only the trails and lists of a remote actor that someone
/// here has opened or received, so for a profile on another instance
/// [remoteHandle] is set and the profile routes ask that instance. They answer
/// from the search index, which stops counting at 1000; the records counted
/// for a local actor have no such limit.

final class ProfileCountsFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<ProfileCounts>,
          (String, {String? remoteHandle})
        > {
  ProfileCountsFamily._()
    : super(
        retry: null,
        name: r'profileCountsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The number of trails and lists of the actor [actorId].
  ///
  /// This server stores only the trails and lists of a remote actor that someone
  /// here has opened or received, so for a profile on another instance
  /// [remoteHandle] is set and the profile routes ask that instance. They answer
  /// from the search index, which stops counting at 1000; the records counted
  /// for a local actor have no such limit.

  ProfileCountsProvider call(String actorId, {String? remoteHandle}) =>
      ProfileCountsProvider._(
        argument: (actorId, remoteHandle: remoteHandle),
        from: this,
      );

  @override
  String toString() => r'profileCountsProvider';
}
