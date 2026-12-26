// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'profile_trails_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ProfileTrailsNotifier)
final profileTrailsProvider = ProfileTrailsNotifierFamily._();

final class ProfileTrailsNotifierProvider
    extends $AsyncNotifierProvider<ProfileTrailsNotifier, ProfileTrailsState> {
  ProfileTrailsNotifierProvider._({
    required ProfileTrailsNotifierFamily super.from,
    required (String, {String? showBlocked}) super.argument,
  }) : super(
         retry: null,
         name: r'profileTrailsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileTrailsNotifierHash();

  @override
  String toString() {
    return r'profileTrailsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  ProfileTrailsNotifier create() => ProfileTrailsNotifier();

  @override
  bool operator ==(Object other) {
    return other is ProfileTrailsNotifierProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileTrailsNotifierHash() =>
    r'9ae215a99be4958c8ad46aab230e4be05c443c62';

final class ProfileTrailsNotifierFamily extends $Family
    with
        $ClassFamilyOverride<
          ProfileTrailsNotifier,
          AsyncValue<ProfileTrailsState>,
          ProfileTrailsState,
          FutureOr<ProfileTrailsState>,
          (String, {String? showBlocked})
        > {
  ProfileTrailsNotifierFamily._()
    : super(
        retry: null,
        name: r'profileTrailsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ProfileTrailsNotifierProvider call(String handle, {String? showBlocked}) =>
      ProfileTrailsNotifierProvider._(
        argument: (handle, showBlocked: showBlocked),
        from: this,
      );

  @override
  String toString() => r'profileTrailsProvider';
}

abstract class _$ProfileTrailsNotifier
    extends $AsyncNotifier<ProfileTrailsState> {
  late final _$args = ref.$arg as (String, {String? showBlocked});
  String get handle => _$args.$1;
  String? get showBlocked => _$args.showBlocked;

  FutureOr<ProfileTrailsState> build(String handle, {String? showBlocked});
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<ProfileTrailsState>, ProfileTrailsState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<ProfileTrailsState>, ProfileTrailsState>,
              AsyncValue<ProfileTrailsState>,
              Object?,
              Object?
            >;
    return element.handleCreate(
      ref,
      () => build(_$args.$1, showBlocked: _$args.showBlocked),
    );
  }
}
