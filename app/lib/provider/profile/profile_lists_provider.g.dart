// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'profile_lists_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ProfileListsNotifier)
final profileListsProvider = ProfileListsNotifierFamily._();

final class ProfileListsNotifierProvider
    extends $AsyncNotifierProvider<ProfileListsNotifier, ProfileListsState> {
  ProfileListsNotifierProvider._({
    required ProfileListsNotifierFamily super.from,
    required (String, {String? showBlocked}) super.argument,
  }) : super(
         retry: null,
         name: r'profileListsProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$profileListsNotifierHash();

  @override
  String toString() {
    return r'profileListsProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  ProfileListsNotifier create() => ProfileListsNotifier();

  @override
  bool operator ==(Object other) {
    return other is ProfileListsNotifierProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$profileListsNotifierHash() =>
    r'2ee11005137d061e4efd5c8eaaea421b1ac89022';

final class ProfileListsNotifierFamily extends $Family
    with
        $ClassFamilyOverride<
          ProfileListsNotifier,
          AsyncValue<ProfileListsState>,
          ProfileListsState,
          FutureOr<ProfileListsState>,
          (String, {String? showBlocked})
        > {
  ProfileListsNotifierFamily._()
    : super(
        retry: null,
        name: r'profileListsProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  ProfileListsNotifierProvider call(String handle, {String? showBlocked}) =>
      ProfileListsNotifierProvider._(
        argument: (handle, showBlocked: showBlocked),
        from: this,
      );

  @override
  String toString() => r'profileListsProvider';
}

abstract class _$ProfileListsNotifier
    extends $AsyncNotifier<ProfileListsState> {
  late final _$args = ref.$arg as (String, {String? showBlocked});
  String get handle => _$args.$1;
  String? get showBlocked => _$args.showBlocked;

  FutureOr<ProfileListsState> build(String handle, {String? showBlocked});
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<ProfileListsState>, ProfileListsState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<ProfileListsState>, ProfileListsState>,
              AsyncValue<ProfileListsState>,
              Object?,
              Object?
            >;
    return element.handleCreate(
      ref,
      () => build(_$args.$1, showBlocked: _$args.showBlocked),
    );
  }
}
