// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'profile_feed_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ProfileFeedNotifier)
final profileFeedProvider = ProfileFeedNotifierFamily._();

final class ProfileFeedNotifierProvider
    extends $AsyncNotifierProvider<ProfileFeedNotifier, ProfileFeedState> {
  ProfileFeedNotifierProvider._({
    required ProfileFeedNotifierFamily super.from,
    required (String, {String? showBlocked}) super.argument,
  }) : super(
         retry: null,
         name: r'profileFeedProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileFeedNotifierHash();

  @override
  String toString() {
    return r'profileFeedProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  ProfileFeedNotifier create() => ProfileFeedNotifier();

  @override
  bool operator ==(Object other) {
    return other is ProfileFeedNotifierProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileFeedNotifierHash() =>
    r'2e8f168ecc259a46cddb9cf4a61620ac9eb71976';

final class ProfileFeedNotifierFamily extends $Family
    with
        $ClassFamilyOverride<
          ProfileFeedNotifier,
          AsyncValue<ProfileFeedState>,
          ProfileFeedState,
          FutureOr<ProfileFeedState>,
          (String, {String? showBlocked})
        > {
  ProfileFeedNotifierFamily._()
    : super(
        retry: null,
        name: r'profileFeedProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ProfileFeedNotifierProvider call(String handle, {String? showBlocked}) =>
      ProfileFeedNotifierProvider._(
        argument: (handle, showBlocked: showBlocked),
        from: this,
      );

  @override
  String toString() => r'profileFeedProvider';
}

abstract class _$ProfileFeedNotifier extends $AsyncNotifier<ProfileFeedState> {
  late final _$args = ref.$arg as (String, {String? showBlocked});
  String get handle => _$args.$1;
  String? get showBlocked => _$args.showBlocked;

  FutureOr<ProfileFeedState> build(String handle, {String? showBlocked});
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<ProfileFeedState>, ProfileFeedState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<ProfileFeedState>, ProfileFeedState>,
              AsyncValue<ProfileFeedState>,
              Object?,
              Object?
            >;
    return element.handleCreate(
      ref,
      () => build(_$args.$1, showBlocked: _$args.showBlocked),
    );
  }
}
