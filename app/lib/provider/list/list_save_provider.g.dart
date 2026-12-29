// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'list_save_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Creates, updates and deletes lists, and refreshes every view that shows
/// them. All methods throw when the server refuses the change.

@ProviderFor(ListSave)
final listSaveProvider = ListSaveProvider._();

/// Creates, updates and deletes lists, and refreshes every view that shows
/// them. All methods throw when the server refuses the change.
final class ListSaveProvider extends $NotifierProvider<ListSave, void> {
  /// Creates, updates and deletes lists, and refreshes every view that shows
  /// them. All methods throw when the server refuses the change.
  ListSaveProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'listSaveProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$listSaveHash();

  @$internal
  @override
  ListSave create() => ListSave();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$listSaveHash() => r'63970fd5eacc3c8e1b0589514da3042f3878f51b';

/// Creates, updates and deletes lists, and refreshes every view that shows
/// them. All methods throw when the server refuses the change.

abstract class _$ListSave extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
